#include "bandit.h"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

static inline float hsum_f32x4(v128_t v) {
    v128_t shuf = wasm_i32x4_shuffle(v, v, 2, 3, 0, 1);
    v128_t sum1 = wasm_f32x4_add(v, shuf);
    v128_t shuf2 = wasm_i32x4_shuffle(sum1, sum1, 1, 0, 3, 2);
    v128_t sum2 = wasm_f32x4_add(sum1, shuf2);
    return wasm_f32x4_extract_lane(sum2, 0);
}

static inline float dot16_simd(const float *a, const float *b) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    for (int i = 0; i < FEAT_DIM; i += 4) {
        v128_t va = wasm_v128_load(&a[i]);
        v128_t vb = wasm_v128_load(&b[i]);
        acc = wasm_f32x4_add(acc, wasm_f32x4_mul(va, vb));
    }
    return hsum_f32x4(acc);
}

static inline void matvec16_simd(const float mat[FEAT_DIM][FEAT_DIM], const float *v, float *out) {
    for (int r = 0; r < FEAT_DIM; r++) {
        out[r] = dot16_simd(mat[r], v);
    }
}

void linucb_init(LinUcbAgent *ag, float alpha, float lambda) {
    ag->alpha = alpha;
    ag->lambda = lambda;
    ag->total_reward = 0.0f;
    float inv_l = 1.0f / lambda;
    for (int a = 0; a < NUM_ARMS; a++) {
        ag->pulls[a] = 0;
        for (int r = 0; r < FEAT_DIM; r++) {
            ag->b[a][r] = 0.0f;
            ag->theta[a][r] = 0.0f;
            for (int c = 0; c < FEAT_DIM; c++) {
                ag->a_inv[a][r][c] = (r == c) ? inv_l : 0.0f;
            }
        }
    }
}

int linucb_select(LinUcbAgent *ag, const float *x) {
    _Alignas(16) float p[FEAT_DIM];
    int best_arm = 0;
    float best_ucb = -1e9f;

    for (int a = 0; a < NUM_ARMS; a++) {
        matvec16_simd(ag->a_inv[a], x, p);
        float mean = dot16_simd(ag->theta[a], x);
        float var = dot16_simd(x, p);
        if (var < 0.0f) var = 0.0f;
        float ucb = mean + ag->alpha * sqrtf(var);
        if (ucb > best_ucb) {
            best_ucb = ucb;
            best_arm = a;
        }
    }
    return best_arm;
}

void linucb_update(LinUcbAgent *ag, int arm, const float *x, float reward) {
    _Alignas(16) float p[FEAT_DIM];
    matvec16_simd(ag->a_inv[arm], x, p);
    float xp = dot16_simd(x, p);
    float inv_denom = 1.0f / (1.0f + xp);

    // Sherman-Morrison rank-1 update: A_inv -= (p * p^T) / (1 + x^T * A_inv * x)
    for (int r = 0; r < FEAT_DIM; r++) {
        v128_t scale = wasm_f32x4_splat(p[r] * inv_denom);
        for (int c = 0; c < FEAT_DIM; c += 4) {
            v128_t row_v = wasm_v128_load(&ag->a_inv[arm][r][c]);
            v128_t p_v = wasm_v128_load(&p[c]);
            v128_t upd = wasm_f32x4_sub(row_v, wasm_f32x4_mul(scale, p_v));
            wasm_v128_store(&ag->a_inv[arm][r][c], upd);
        }
    }

    // Update b += reward * x via SIMD128 and recompute ridge weight theta = A_inv * b
    v128_t vrew = wasm_f32x4_splat(reward);
    for (int i = 0; i < FEAT_DIM; i += 4) {
        v128_t vb = wasm_v128_load(&ag->b[arm][i]);
        v128_t vx = wasm_v128_load(&x[i]);
        wasm_v128_store(&ag->b[arm][i], wasm_f32x4_add(vb, wasm_f32x4_mul(vrew, vx)));
    }
    matvec16_simd(ag->a_inv[arm], ag->b[arm], ag->theta[arm]);
    ag->pulls[arm]++;
    ag->total_reward += reward;
}

static inline float rng_uniform(uint64_t *rng) {
    uint64_t v = glorp_splitmix64(rng);
    float u = (float)((uint32_t)(v >> 40)) * (1.0f / 16777216.0f);
    return (u < 1e-6f) ? 1e-6f : (u > 0.999999f ? 0.999999f : u);
}

static float rng_normal(uint64_t *rng) {
    float u1 = rng_uniform(rng);
    float u2 = rng_uniform(rng);
    return sqrtf(-2.0f * logf(u1)) * cosf(6.283185307f * u2);
}

// Marsaglia-Tsang exact Gamma(shape, 1) sampler for Beta posterior sampling
static float gamma_sample(float shape, uint64_t *rng) {
    if (shape < 1.0f) {
        float u = rng_uniform(rng);
        return gamma_sample(shape + 1.0f, rng) * powf(u, 1.0f / shape);
    }
    float d = shape - (1.0f / 3.0f);
    float c = 1.0f / sqrtf(9.0f * d);
    for (int iter = 0; iter < 64; iter++) {
        float x = rng_normal(rng);
        float v = 1.0f + c * x;
        if (v <= 0.0f) continue;
        v = v * v * v;
        float u = rng_uniform(rng);
        float x2 = x * x;
        if (u < 1.0f - 0.0331f * x2 * x2) return d * v;
        if (logf(u) < 0.5f * x2 + d * (1.0f - v + logf(v))) return d * v;
    }
    return d;
}

void thompson_init(ThompsonAgent *ag, float discount) {
    ag->discount = discount;
    ag->total_reward = 0.0f;
    for (int a = 0; a < NUM_ARMS; a++) {
        ag->alpha_post[a] = 1.0f;
        ag->beta_post[a] = 1.0f;
        ag->pulls[a] = 0;
    }
}

int thompson_select(ThompsonAgent *ag, uint64_t *rng) {
    int best_arm = 0;
    float best_sample = -1.0f;
    for (int a = 0; a < NUM_ARMS; a++) {
        float ga = gamma_sample(ag->alpha_post[a], rng);
        float gb = gamma_sample(ag->beta_post[a], rng);
        float sample = ga / (ga + gb + 1e-9f);
        if (sample > best_sample) {
            best_sample = sample;
            best_arm = a;
        }
    }
    return best_arm;
}

void thompson_update(ThompsonAgent *ag, int arm, float reward) {
    // Discounted non-stationary posterior update keeping Beta prior floor >= 1.0
    for (int a = 0; a < NUM_ARMS; a++) {
        ag->alpha_post[a] = 1.0f + (ag->alpha_post[a] - 1.0f) * ag->discount;
        ag->beta_post[a] = 1.0f + (ag->beta_post[a] - 1.0f) * ag->discount;
    }
    ag->alpha_post[arm] += reward;
    ag->beta_post[arm] += (1.0f - reward);
    ag->pulls[arm]++;
    ag->total_reward += reward;
}

void ucb1_init(Ucb1TunedAgent *ag) {
    ag->total_steps = 0;
    ag->total_reward = 0.0f;
    for (int a = 0; a < NUM_ARMS; a++) {
        ag->sum_r[a] = 0.0f;
        ag->sum_r2[a] = 0.0f;
        ag->pulls[a] = 0;
    }
}

int ucb1_select(Ucb1TunedAgent *ag) {
    for (int a = 0; a < NUM_ARMS; a++) {
        if (ag->pulls[a] == 0) return a;
    }
    float ln_t = logf((float)ag->total_steps + 1.0f);
    int best_arm = 0;
    float best_score = -1e9f;
    for (int a = 0; a < NUM_ARMS; a++) {
        float n = (float)ag->pulls[a];
        float mean = ag->sum_r[a] / n;
        float var = (ag->sum_r2[a] / n) - mean * mean;
        if (var < 0.0f) var = 0.0f;
        float v_bound = var + sqrtf((2.0f * ln_t) / n);
        if (v_bound > 0.25f) v_bound = 0.25f;
        float score = mean + sqrtf((ln_t / n) * v_bound);
        if (score > best_score) {
            best_score = score;
            best_arm = a;
        }
    }
    return best_arm;
}

void ucb1_update(Ucb1TunedAgent *ag, int arm, float reward) {
    ag->pulls[arm]++;
    ag->total_steps++;
    ag->sum_r[arm] += reward;
    ag->sum_r2[arm] += reward * reward;
    ag->total_reward += reward;
}
