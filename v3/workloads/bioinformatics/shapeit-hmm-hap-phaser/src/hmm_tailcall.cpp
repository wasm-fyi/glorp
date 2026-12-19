#include "phaser.hpp"
#include <string.h>

namespace shapeit {

// Deterministic natural log approximation for positive scaling factors in (0, 1]
static inline float approx_logf(float x) {
    if (x <= 1.0e-30f) return -69.07755f;
    union { float f; uint32_t u; } v;
    v.f = x;
    int exp_unbiased = static_cast<int>((v.u >> 23) & 0xFFu) - 127;
    // Normalize mantissa m in [1.0, 2.0)
    v.u = (v.u & 0x007FFFFFu) | 0x3F800000u;
    float m = v.f;
    // Polynomial approximation of ln(m) via y = (m-1)/(m+1)
    float y = (m - 1.0f) / (m + 1.0f);
    float y2 = y * y;
    float lnm = 2.0f * y * (1.0f + y2 * (0.33333333f + y2 * 0.20000000f));
    return static_cast<float>(exp_unbiased) * 0.69314718f + lnm;
}

static void *aligned16(size_t bytes) {
    uint8_t *raw = static_cast<uint8_t *>(glorp_malloc(bytes + 16));
    uintptr_t aligned = (reinterpret_cast<uintptr_t>(raw) + 15u) & ~static_cast<uintptr_t>(15u);
    return reinterpret_cast<void *>(aligned);
}

void allocate_hmm(HmmWorkspace *w) {
    w->alpha        = static_cast<float *>(aligned16(NUM_SITES * K2_STATES * sizeof(float)));
    w->beta         = static_cast<float *>(aligned16(NUM_SITES * K2_STATES * sizeof(float)));
    w->vit_prev     = static_cast<float *>(aligned16(K2_STATES * sizeof(float)));
    w->vit_curr     = static_cast<float *>(aligned16(K2_STATES * sizeof(float)));
    w->vit_back     = static_cast<uint16_t *>(aligned16(NUM_SITES * K2_STATES * sizeof(uint16_t)));
    w->cond_alleles = static_cast<uint8_t *>(aligned16(NUM_SITES * K_STATES));
    w->fwd_scale    = static_cast<float *>(aligned16(NUM_SITES * sizeof(float)));
    w->post_01      = static_cast<float *>(aligned16(NUM_SITES * sizeof(float)));
}

// Emission probabilities for Li-Stephens diploid phasing HMM (epsilon = 0.002)
static constexpr float E_MATCH     = 0.996f;
static constexpr float E_MISMATCH1 = 0.0038f;
static constexpr float E_MISMATCH2 = 0.0002f;
static constexpr float E_MISSING   = 1.0f;

static inline float diploid_emission(uint8_t gt, uint8_t a0, uint8_t a1) {
    if (gt == GT_MISSING) return E_MISSING;
    uint8_t d = static_cast<uint8_t>(a0 + a1);
    int diff = static_cast<int>(gt) - static_cast<int>(d);
    if (diff == 0) return E_MATCH;
    if (diff == 1 || diff == -1) return E_MISMATCH1;
    return E_MISMATCH2;
}

// Context passed across tail-call HMM transition steps
struct HmmContext {
    const CohortData *cohort;
    const uint8_t *gt;
    HmmWorkspace *w;
    int target_idx;
};

// Forward declaration of mutually tail-recursive HMM step handlers (noinline guarantees Wasm return_call)
__attribute__((noinline))
static int64_t hmm_forward_hom_step(const HmmContext *ctx, int m, int64_t loglik_q8);
__attribute__((noinline))
static int64_t hmm_forward_het_step(const HmmContext *ctx, int m, int64_t loglik_q8);
__attribute__((noinline))
static int64_t hmm_forward_miss_step(const HmmContext *ctx, int m, int64_t loglik_q8);

// Compute factored O(K^2) Li-Stephens diploid transition using Wasm 3.0 relaxed SIMD
// P_m[i,j] = stay2 * alpha[i,j] + cross * (R[i] + C[j]) + sw2 * total
static inline float compute_transition_and_emit(
    const float *prev,
    float *curr,
    float *row_sum,
    float *col_sum,
    const uint8_t *alleles,
    uint8_t gt,
    float rho) {

    const float stay = 1.0f - rho;
    const float sw   = rho * (1.0f / static_cast<float>(K_STATES));
    const float stay2 = stay * stay;
    const float cross = stay * sw;
    const float sw2   = sw * sw;

    // 1. Compute row marginals R[i], col marginals C[j], and total sum T
    for (int j = 0; j < K_STATES; j += 4) {
        wasm_v128_store(col_sum + j, wasm_f32x4_splat(0.0f));
    }

    float total = 0.0f;
    for (int i = 0; i < K_STATES; i++) {
        const float *row = prev + i * K_STATES;
        v128_t r_acc = wasm_f32x4_splat(0.0f);
        for (int j = 0; j < K_STATES; j += 4) {
            v128_t v = wasm_v128_load(row + j);
            r_acc = wasm_f32x4_add(r_acc, v);
            v128_t c_old = wasm_v128_load(col_sum + j);
            wasm_v128_store(col_sum + j, wasm_f32x4_add(c_old, v));
        }
        float rs = wasm_f32x4_extract_lane(r_acc, 0) +
                   wasm_f32x4_extract_lane(r_acc, 1) +
                   wasm_f32x4_extract_lane(r_acc, 2) +
                   wasm_f32x4_extract_lane(r_acc, 3);
        row_sum[i] = rs;
        total += rs;
    }

    const v128_t v_stay2 = wasm_f32x4_splat(stay2);
    const v128_t v_cross = wasm_f32x4_splat(cross);
    const v128_t v_base_t = wasm_f32x4_splat(sw2 * total);

    // Precompute emission vector for alleles[j] given a0=0 and a0=1
    float emit_a0[K_STATES] __attribute__((aligned(16)));
    float emit_a1[K_STATES] __attribute__((aligned(16)));
    for (int j = 0; j < K_STATES; j++) {
        uint8_t aj = alleles[j];
        emit_a0[j] = diploid_emission(gt, 0, aj);
        emit_a1[j] = diploid_emission(gt, 1, aj);
    }

    // 2. Factored transition + emission via Wasm 3.0 f32x4.relaxed_madd!
    v128_t sum_v = wasm_f32x4_splat(0.0f);
    for (int i = 0; i < K_STATES; i++) {
        const float *row = prev + i * K_STATES;
        float *dst = curr + i * K_STATES;
        const float *emit_row = alleles[i] ? emit_a1 : emit_a0;
        const v128_t v_ri = wasm_f32x4_splat(row_sum[i]);

        for (int j = 0; j < K_STATES; j += 4) {
            v128_t a_ij = wasm_v128_load(row + j);
            v128_t cj   = wasm_v128_load(col_sum + j);
            v128_t em   = wasm_v128_load(emit_row + j);

            // trans = stay2 * a_ij + cross * (R[i] + C[j]) + sw2 * total
            v128_t rc = wasm_f32x4_add(v_ri, cj);
            v128_t t1 = wasm_f32x4_relaxed_madd(v_cross, rc, v_base_t);
            v128_t trans = wasm_f32x4_relaxed_madd(v_stay2, a_ij, t1);
            v128_t out = wasm_f32x4_mul(trans, em);

            wasm_v128_store(dst + j, out);
            sum_v = wasm_f32x4_add(sum_v, out);
        }
    }

    float norm = wasm_f32x4_extract_lane(sum_v, 0) +
                 wasm_f32x4_extract_lane(sum_v, 1) +
                 wasm_f32x4_extract_lane(sum_v, 2) +
                 wasm_f32x4_extract_lane(sum_v, 3);
    if (norm < 1.0e-30f) norm = 1.0e-30f;

    const v128_t v_inv = wasm_f32x4_splat(1.0f / norm);
    for (int idx = 0; idx < K2_STATES; idx += 4) {
        v128_t v = wasm_v128_load(curr + idx);
        wasm_v128_store(curr + idx, wasm_f32x4_mul(v, v_inv));
    }
    return norm;
}

static inline int64_t dispatch_next_forward(const HmmContext *ctx, int next_m, int64_t loglik_q8) {
    if (next_m >= NUM_SITES) {
        return loglik_q8;
    }
    uint8_t g = ctx->gt[next_m];
    if (g == GT_HET) {
        __attribute__((musttail)) return hmm_forward_het_step(ctx, next_m, loglik_q8);
    } else if (g == GT_MISSING) {
        __attribute__((musttail)) return hmm_forward_miss_step(ctx, next_m, loglik_q8);
    } else {
        __attribute__((musttail)) return hmm_forward_hom_step(ctx, next_m, loglik_q8);
    }
}

// Tail-call forward handler for Homozygous markers (0/0 or 1/1)
static int64_t hmm_forward_hom_step(const HmmContext *ctx, int m, int64_t loglik_q8) {
    HmmWorkspace *w = ctx->w;
    float rho = ctx->cohort->gmap.rho[m];
    // Window-boundary surrogate re-indexing increases effective switch rate slightly
    if ((m & (WINDOW_SIZE - 1)) == 0 && m > 0) {
        rho = rho + 0.12f * (1.0f - rho);
    }
    float norm = compute_transition_and_emit(
        w->alpha + (m - 1) * K2_STATES,
        w->alpha + m * K2_STATES,
        w->row_sum,
        w->col_sum,
        w->cond_alleles + m * K_STATES,
        ctx->gt[m],
        rho);
    w->fwd_scale[m] = norm;
    int32_t ll_step = __builtin_wasm_trunc_saturate_s_i32_f32(approx_logf(norm) * 256.0f);
    __attribute__((musttail)) return dispatch_next_forward(ctx, m + 1, loglik_q8 + ll_step);
}

// Tail-call forward handler for Heterozygous markers (0/1 - primary phasing loci)
static int64_t hmm_forward_het_step(const HmmContext *ctx, int m, int64_t loglik_q8) {
    HmmWorkspace *w = ctx->w;
    float rho = ctx->cohort->gmap.rho[m];
    if ((m & (WINDOW_SIZE - 1)) == 0 && m > 0) {
        rho = rho + 0.12f * (1.0f - rho);
    }
    float norm = compute_transition_and_emit(
        w->alpha + (m - 1) * K2_STATES,
        w->alpha + m * K2_STATES,
        w->row_sum,
        w->col_sum,
        w->cond_alleles + m * K_STATES,
        GT_HET,
        rho);
    w->fwd_scale[m] = norm;
    int32_t ll_step = __builtin_wasm_trunc_saturate_s_i32_f32(approx_logf(norm) * 256.0f);
    __attribute__((musttail)) return dispatch_next_forward(ctx, m + 1, loglik_q8 + ll_step);
}

// Tail-call forward handler for Missing markers (./. - imputation loci)
static int64_t hmm_forward_miss_step(const HmmContext *ctx, int m, int64_t loglik_q8) {
    HmmWorkspace *w = ctx->w;
    float rho = ctx->cohort->gmap.rho[m];
    if ((m & (WINDOW_SIZE - 1)) == 0 && m > 0) {
        rho = rho + 0.12f * (1.0f - rho);
    }
    float norm = compute_transition_and_emit(
        w->alpha + (m - 1) * K2_STATES,
        w->alpha + m * K2_STATES,
        w->row_sum,
        w->col_sum,
        w->cond_alleles + m * K_STATES,
        GT_MISSING,
        rho);
    w->fwd_scale[m] = norm;
    int32_t ll_step = __builtin_wasm_trunc_saturate_s_i32_f32(approx_logf(norm) * 256.0f);
    __attribute__((musttail)) return dispatch_next_forward(ctx, m + 1, loglik_q8 + ll_step);
}

// Tail-call Backward Pass + Posterior Phase Probability Accumulation (site m -> m-1)
__attribute__((noinline))
static int32_t hmm_backward_step(const HmmContext *ctx, int m, int32_t het_acc) {
    HmmWorkspace *w = ctx->w;
    const float *alpha_m = w->alpha + m * K2_STATES;
    const float *beta_m  = w->beta  + m * K2_STATES;
    const uint8_t *al_m  = w->cond_alleles + m * K_STATES;

    // Accumulate posterior probabilities for ordered allele pairs (0,0), (0,1), (1,0), (1,1)
    float p_pair[4] = {0.0f, 0.0f, 0.0f, 0.0f};
    for (int i = 0; i < K_STATES; i++) {
        uint8_t a0 = al_m[i];
        int base_idx = static_cast<int>(a0) << 1;
        const float *ar = alpha_m + i * K_STATES;
        const float *br = beta_m  + i * K_STATES;
        for (int j = 0; j < K_STATES; j++) {
            p_pair[base_idx | al_m[j]] += ar[j] * br[j];
        }
    }

    float p01_tot = p_pair[1] + p_pair[2];
    if (p01_tot > 1.0e-30f) {
        w->post_01[m] = p_pair[1] / p01_tot;
    } else {
        w->post_01[m] = 0.5f;
    }

    if (ctx->gt[m] == GT_HET) {
        het_acc++;
    }

    if (m == 0) {
        return het_acc;
    }

    // Propagate beta[m] -> beta[m-1] through factored O(K^2) Li-Stephens transition
    float rho = ctx->cohort->gmap.rho[m];
    if ((m & (WINDOW_SIZE - 1)) == 0) {
        rho = rho + 0.12f * (1.0f - rho);
    }
    const float stay = 1.0f - rho;
    const float sw   = rho * (1.0f / static_cast<float>(K_STATES));
    const float stay2 = stay * stay;
    const float cross = stay * sw;
    const float sw2   = sw * sw;

    // Form weighted beta_e[i,j] = beta[m][i,j] * emit(gt[m], al_m[i], al_m[j])
    uint8_t g_m = ctx->gt[m];
    float emit_a0[K_STATES] __attribute__((aligned(16)));
    float emit_a1[K_STATES] __attribute__((aligned(16)));
    for (int j = 0; j < K_STATES; j++) {
        emit_a0[j] = diploid_emission(g_m, 0, al_m[j]);
        emit_a1[j] = diploid_emission(g_m, 1, al_m[j]);
    }

    float *row_sum = w->row_sum;
    float *col_sum = w->col_sum;
    for (int j = 0; j < K_STATES; j += 4) {
        wasm_v128_store(col_sum + j, wasm_f32x4_splat(0.0f));
    }

    float *b_prev = w->beta + (m - 1) * K2_STATES;
    float total = 0.0f;
    for (int i = 0; i < K_STATES; i++) {
        const float *br = beta_m + i * K_STATES;
        float *tmp_r = b_prev + i * K_STATES; // temporarily store beta_e here
        const float *em_r = al_m[i] ? emit_a1 : emit_a0;
        v128_t r_acc = wasm_f32x4_splat(0.0f);
        for (int j = 0; j < K_STATES; j += 4) {
            v128_t be = wasm_f32x4_mul(wasm_v128_load(br + j), wasm_v128_load(em_r + j));
            wasm_v128_store(tmp_r + j, be);
            r_acc = wasm_f32x4_add(r_acc, be);
            wasm_v128_store(col_sum + j, wasm_f32x4_add(wasm_v128_load(col_sum + j), be));
        }
        float rs = wasm_f32x4_extract_lane(r_acc, 0) +
                   wasm_f32x4_extract_lane(r_acc, 1) +
                   wasm_f32x4_extract_lane(r_acc, 2) +
                   wasm_f32x4_extract_lane(r_acc, 3);
        row_sum[i] = rs;
        total += rs;
    }

    const v128_t v_stay2  = wasm_f32x4_splat(stay2);
    const v128_t v_cross  = wasm_f32x4_splat(cross);
    const v128_t v_base_t = wasm_f32x4_splat(sw2 * total);

    v128_t sum_v = wasm_f32x4_splat(0.0f);
    for (int i = 0; i < K_STATES; i++) {
        float *dst = b_prev + i * K_STATES;
        const v128_t v_ri = wasm_f32x4_splat(row_sum[i]);
        for (int j = 0; j < K_STATES; j += 4) {
            v128_t be = wasm_v128_load(dst + j);
            v128_t cj = wasm_v128_load(col_sum + j);
            v128_t t1 = wasm_f32x4_relaxed_madd(v_cross, wasm_f32x4_add(v_ri, cj), v_base_t);
            v128_t out = wasm_f32x4_relaxed_madd(v_stay2, be, t1);
            wasm_v128_store(dst + j, out);
            sum_v = wasm_f32x4_add(sum_v, out);
        }
    }

    float norm = wasm_f32x4_extract_lane(sum_v, 0) +
                 wasm_f32x4_extract_lane(sum_v, 1) +
                 wasm_f32x4_extract_lane(sum_v, 2) +
                 wasm_f32x4_extract_lane(sum_v, 3);
    if (norm < 1.0e-30f) norm = 1.0e-30f;
    const v128_t v_inv = wasm_f32x4_splat(1.0f / norm);
    for (int idx = 0; idx < K2_STATES; idx += 4) {
        wasm_v128_store(b_prev + idx, wasm_f32x4_mul(wasm_v128_load(b_prev + idx), v_inv));
    }

    __attribute__((musttail)) return hmm_backward_step(ctx, m - 1, het_acc);
}

// Tail-call Viterbi forward max-product step in log-space (O(K^2) factored max!)
// Notice: max over (i', j') splits into 4 exact cases:
//   1. stay both:  vit_prev[i, j] + log(stay2)
//   2. switch j:   row_max[i]     + log(cross)
//   3. switch i:   col_max[j]     + log(cross)
//   4. switch both: global_max    + log(sw2)
__attribute__((noinline))
static uint16_t hmm_viterbi_step(const HmmContext *ctx, int m) {
    HmmWorkspace *w = ctx->w;
    if (m >= NUM_SITES) {
        int best_s = 0;
        float best_v = w->vit_prev[0];
        for (int s = 1; s < K2_STATES; s++) {
            if (w->vit_prev[s] > best_v) {
                best_v = w->vit_prev[s];
                best_s = s;
            }
        }
        return static_cast<uint16_t>(best_s);
    }

    float rho = ctx->cohort->gmap.rho[m];
    if ((m & (WINDOW_SIZE - 1)) == 0) rho = rho + 0.12f * (1.0f - rho);
    const float stay = 1.0f - rho;
    const float sw   = rho * (1.0f / static_cast<float>(K_STATES));
    const float l_stay2 = approx_logf(stay * stay);
    const float l_cross = approx_logf(stay * sw);
    const float l_sw2   = approx_logf(sw * sw);

    float row_max[K_STATES];
    uint16_t row_arg[K_STATES];
    float col_max[K_STATES];
    uint16_t col_arg[K_STATES];

    for (int j = 0; j < K_STATES; j++) {
        col_max[j] = -1.0e30f;
        col_arg[j] = 0;
    }

    float glob_max = -1.0e30f;
    uint16_t glob_arg = 0;

    for (int i = 0; i < K_STATES; i++) {
        float rm = -1.0e30f;
        uint16_t ra = 0;
        const float *vp = w->vit_prev + i * K_STATES;
        for (int j = 0; j < K_STATES; j++) {
            float val = vp[j];
            uint16_t st = static_cast<uint16_t>(i * K_STATES + j);
            if (val > rm) { rm = val; ra = st; }
            if (val > col_max[j]) { col_max[j] = val; col_arg[j] = st; }
            if (val > glob_max) { glob_max = val; glob_arg = st; }
        }
        row_max[i] = rm;
        row_arg[i] = ra;
    }

    const uint8_t *al = w->cond_alleles + m * K_STATES;
    uint8_t g = ctx->gt[m];
    uint16_t *bp_row = w->vit_back + m * K2_STATES;

    // Emission log-probabilities
    const float l_em_match = approx_logf(E_MATCH);
    const float l_em_mis1  = approx_logf(E_MISMATCH1);
    const float l_em_mis2  = approx_logf(E_MISMATCH2);

    float g_cand = glob_max + l_sw2;
    for (int i = 0; i < K_STATES; i++) {
        uint8_t a0 = al[i];
        float r_cand = row_max[i] + l_cross;
        uint16_t r_st = row_arg[i];
        const float *vp = w->vit_prev + i * K_STATES;
        float *vc = w->vit_curr + i * K_STATES;

        for (int j = 0; j < K_STATES; j++) {
            float best = vp[j] + l_stay2;
            uint16_t best_st = static_cast<uint16_t>(i * K_STATES + j);

            if (r_cand > best) { best = r_cand; best_st = r_st; }
            float c_cand = col_max[j] + l_cross;
            if (c_cand > best) { best = c_cand; best_st = col_arg[j]; }
            if (g_cand > best) { best = g_cand; best_st = glob_arg; }

            float lem = 0.0f;
            if (g != GT_MISSING) {
                int diff = static_cast<int>(g) - static_cast<int>(a0 + al[j]);
                if (diff == 0) lem = l_em_match;
                else if (diff == 1 || diff == -1) lem = l_em_mis1;
                else lem = l_em_mis2;
            }
            vc[j] = best + lem;
            bp_row[i * K_STATES + j] = best_st;
        }
    }

    // Swap vit_prev / vit_curr via memcpy (bulk-memory)
    memcpy(w->vit_prev, w->vit_curr, K2_STATES * sizeof(float));
    __attribute__((musttail)) return hmm_viterbi_step(ctx, m + 1);
}

// Tail-call Viterbi + Posterior Consensus Traceback (site m -> 0)
__attribute__((noinline))
static void hmm_traceback_step(
    const HmmContext *ctx,
    int m,
    uint16_t state,
    uint8_t *out_h0,
    uint8_t *out_h1,
    uint8_t *out_qual) {

    HmmWorkspace *w = ctx->w;
    const uint8_t *al = w->cond_alleles + m * K_STATES;
    uint8_t g = ctx->gt[m];
    int i = static_cast<int>(state) / K_STATES;
    int j = static_cast<int>(state) % K_STATES;

    if (g == GT_HOM_REF) {
        out_h0[m] = 0;
        out_h1[m] = 0;
        out_qual[m] = 99;
    } else if (g == GT_HOM_ALT) {
        out_h0[m] = 1;
        out_h1[m] = 1;
        out_qual[m] = 99;
    } else if (g == GT_HET) {
        // Combine marginal forward-backward posterior P(0|1) with Viterbi tie-break
        float p01 = w->post_01[m];
        uint8_t call_01;
        if (p01 > 0.502f) {
            call_01 = 1;
        } else if (p01 < 0.498f) {
            call_01 = 0;
        } else {
            call_01 = (al[i] == 0 && al[j] == 1) ? 1 : 0;
        }
        out_h0[m] = call_01 ? 0u : 1u;
        out_h1[m] = call_01 ? 1u : 0u;

        // Quantize posterior phase confidence via nontrapping fptoint
        float conf = (p01 >= 0.5f) ? p01 : (1.0f - p01);
        float err = 1.0f - conf;
        if (err < 1.0e-5f) err = 1.0e-5f;
        // Phred-like scaled confidence in [0..99]
        float q_raw = (-4.3429448f * approx_logf(err)) * 2.0f;
        int32_t q = __builtin_wasm_trunc_saturate_s_i32_f32(q_raw);
        if (q < 0) q = 0;
        if (q > 99) q = 99;
        out_qual[m] = static_cast<uint8_t>(q);
    } else {
        // Missing genotype: impute from Viterbi diploid surrogate state (i, j)
        out_h0[m] = al[i];
        out_h1[m] = al[j];
        out_qual[m] = 45;
    }

    if (m == 0) {
        return;
    }
    uint16_t prev_state = w->vit_back[m * K2_STATES + state];
    __attribute__((musttail)) return hmm_traceback_step(ctx, m - 1, prev_state, out_h0, out_h1, out_qual);
}

int64_t phase_target_diploid_hmm(
    const CohortData *c,
    const uint16_t *target_surrogates,
    int target_idx,
    int iter,
    HmmWorkspace *w,
    uint8_t *out_hap0,
    uint8_t *out_hap1,
    uint8_t *out_qual) {

    const uint8_t *gt = c->target_gt + target_idx * NUM_SITES;

    // Pack K surrogate alleles into site-major layout cond_alleles[m][k]
    for (int win = 0; win < NUM_WINDOWS; win++) {
        const uint16_t *win_s = target_surrogates + win * K_STATES;
        int m_start = win * WINDOW_SIZE;
        int m_end   = m_start + WINDOW_SIZE;
        for (int m = m_start; m < m_end; m++) {
            uint8_t *dst = w->cond_alleles + m * K_STATES;
            for (int k = 0; k < K_STATES; k++) {
                dst[k] = c->pool_haps[static_cast<size_t>(win_s[k]) * NUM_SITES + m];
            }
        }
    }

    // Initialize site m = 0 forward probabilities and Viterbi scores
    const float prior = 1.0f / static_cast<float>(K2_STATES);
    const uint8_t *al0 = w->cond_alleles;
    uint8_t g0 = gt[0];
    float sum0 = 0.0f;
    for (int i = 0; i < K_STATES; i++) {
        for (int j = 0; j < K_STATES; j++) {
            float em = diploid_emission(g0, al0[i], al0[j]);
            float p0 = prior * em;
            w->alpha[i * K_STATES + j] = p0;
            w->vit_prev[i * K_STATES + j] = approx_logf(p0);
            w->vit_back[i * K_STATES + j] = 0;
            sum0 += p0;
        }
    }
    if (sum0 < 1.0e-30f) sum0 = 1.0e-30f;
    for (int s = 0; s < K2_STATES; s++) {
        w->alpha[s] /= sum0;
    }
    w->fwd_scale[0] = sum0;
    int64_t ll0 = static_cast<int64_t>(__builtin_wasm_trunc_saturate_s_i32_f32(approx_logf(sum0) * 256.0f));

    HmmContext ctx;
    ctx.cohort = c;
    ctx.gt = gt;
    ctx.w = w;
    ctx.target_idx = target_idx;

    // 1. Tail-call Forward Pass (m = 1 .. NUM_SITES-1)
    int64_t total_ll = dispatch_next_forward(&ctx, 1, ll0);

    // 2. Initialize beta[NUM_SITES-1] = 1/K^2 and run Tail-call Backward Pass
    float *b_last = w->beta + (NUM_SITES - 1) * K2_STATES;
    const v128_t v_unif = wasm_f32x4_splat(prior);
    for (int s = 0; s < K2_STATES; s += 4) {
        wasm_v128_store(b_last + s, v_unif);
    }
    int32_t hets = hmm_backward_step(&ctx, NUM_SITES - 1, 0);

    // 3. Tail-call Viterbi Decoding + Tail-call Consensus Traceback
    uint16_t best_end = hmm_viterbi_step(&ctx, 1);
    hmm_traceback_step(&ctx, NUM_SITES - 1, best_end, out_hap0, out_hap1, out_qual);

    return total_ll + static_cast<int64_t>(hets) * static_cast<int64_t>(iter + 1);
}

} // namespace shapeit
