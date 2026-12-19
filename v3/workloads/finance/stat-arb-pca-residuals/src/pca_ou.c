#include "stat_arb.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

static inline float hsum_f32x4(v128_t v) {
    v128_t sh1 = wasm_i32x4_shuffle(v, v, 2, 3, 0, 1);
    v128_t s1  = wasm_f32x4_add(v, sh1);
    v128_t sh2 = wasm_i32x4_shuffle(s1, s1, 1, 0, 3, 2);
    return wasm_f32x4_extract_lane(wasm_f32x4_add(s1, sh2), 0);
}

static float rand_norm(uint64_t *rng) {
    float s = 0.0f;
    for (int i = 0; i < 6; ++i) {
        uint64_t r = glorp_splitmix64(rng) >> 11;
        s += (float)((double)r / 9007199254740992.0);
    }
    return (s - 3.0f) * 1.41421356f;
}

void sa_generate_returns(uint64_t seed, float returns_panel[SA_N_STOCKS][SA_N_DAYS]) {
    uint64_t rng = seed;
    float mkt_f[SA_N_DAYS];
    float sec_f[SA_N_SECTORS][SA_N_DAYS];

    for (int t = 0; t < SA_N_DAYS; ++t) {
        mkt_f[t] = 0.011f * rand_norm(&rng);
        for (int s = 0; s < SA_N_SECTORS; ++s) {
            sec_f[s][t] = 0.0075f * rand_norm(&rng);
        }
    }

    for (int i = 0; i < SA_N_STOCKS; ++i) {
        int sec = i % SA_N_SECTORS;
        float beta_m = 0.65f + 0.018f * (float)i;
        float beta_s = 0.35f + 0.08f * (float)((i * 3) % 5);
        float theta = 0.14f + 0.02f * (float)(i % 4);
        float ou_level = 0.0f;

        for (int t = 0; t < SA_N_DAYS; ++t) {
            float prev_ou = ou_level;
            ou_level = (1.0f - theta) * ou_level + 0.0055f * rand_norm(&rng);
            float idio_ret = ou_level - prev_ou;
            returns_panel[i][t] = beta_m * mkt_f[t] + beta_s * sec_f[sec][t] + idio_ret;
        }
    }
}

/* Relaxed-SIMD dot product of two aligned 60-element float vectors */
static inline float dot_win_relaxed(const float *a, const float *b) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    for (int t = 0; t < SA_WIN_DAYS; t += 4) {
        v128_t va = wasm_v128_load(&a[t]);
        v128_t vb = wasm_v128_load(&b[t]);
        acc = wasm_f32x4_relaxed_madd(va, vb, acc);
    }
    return hsum_f32x4(acc);
}

/* Solve K x K linear system via Gaussian elimination with partial pivoting */
static void solve_linear_k(float A[SA_K_FACTORS][SA_K_FACTORS], float b[SA_K_FACTORS], float x[SA_K_FACTORS]) {
    for (int k = 0; k < SA_K_FACTORS; ++k) {
        int piv = k;
        float best = fabsf(A[k][k]);
        for (int r = k + 1; r < SA_K_FACTORS; ++r) {
            float v = fabsf(A[r][k]);
            if (v > best) { best = v; piv = r; }
        }
        if (piv != k) {
            for (int c = k; c < SA_K_FACTORS; ++c) {
                float tmp = A[k][c]; A[k][c] = A[piv][c]; A[piv][c] = tmp;
            }
            float tb = b[k]; b[k] = b[piv]; b[piv] = tb;
        }
        float diag = A[k][k];
        if (fabsf(diag) < 1.0e-9f) diag = (diag >= 0.0f) ? 1.0e-9f : -1.0e-9f;
        for (int r = k + 1; r < SA_K_FACTORS; ++r) {
            float f = A[r][k] / diag;
            for (int c = k; c < SA_K_FACTORS; ++c) A[r][c] -= f * A[k][c];
            b[r] -= f * b[k];
        }
    }
    for (int k = SA_K_FACTORS - 1; k >= 0; --k) {
        float s = b[k];
        for (int c = k + 1; c < SA_K_FACTORS; ++c) s -= A[k][c] * x[c];
        float diag = A[k][k];
        if (fabsf(diag) < 1.0e-9f) diag = 1.0e-9f;
        x[k] = s / diag;
    }
}

void sa_run_window(
    const float returns_panel[SA_N_STOCKS][SA_N_DAYS],
    int32_t t_start,
    StatArbWindowResult *out_res
) {
    float _Alignas(16) Z[SA_N_STOCKS][SA_WIN_DAYS];
    float _Alignas(16) R_win[SA_N_STOCKS][SA_WIN_DAYS];
    float sigma[SA_N_STOCKS];

    /* 1. Extract window & standardize returns */
    for (int i = 0; i < SA_N_STOCKS; ++i) {
        float sum = 0.0f;
        for (int t = 0; t < SA_WIN_DAYS; ++t) {
            float r = returns_panel[i][t_start + t];
            R_win[i][t] = r;
            sum += r;
        }
        float mu = sum / (float)SA_WIN_DAYS;
        float var = 0.0f;
        for (int t = 0; t < SA_WIN_DAYS; ++t) {
            float d = R_win[i][t] - mu;
            var += d * d;
        }
        float sd = sqrtf(var / (float)(SA_WIN_DAYS - 1));
        if (sd < 1.0e-5f) sd = 1.0e-5f;
        sigma[i] = sd;
        float inv_sd = 1.0f / sd;
        for (int t = 0; t < SA_WIN_DAYS; ++t) {
            Z[i][t] = (R_win[i][t] - mu) * inv_sd;
        }
    }

    /* 2. Empirical correlation matrix C[N][N] via relaxed-SIMD FMA */
    float *C = (float *)glorp_malloc(sizeof(float) * SA_N_STOCKS * SA_N_STOCKS);
    float *V = (float *)glorp_malloc(sizeof(float) * SA_N_STOCKS * SA_N_STOCKS);
    float inv_nm1 = 1.0f / (float)(SA_WIN_DAYS - 1);

    for (int i = 0; i < SA_N_STOCKS; ++i) {
        for (int j = i; j < SA_N_STOCKS; ++j) {
            float corr = (i == j) ? 1.0f : dot_win_relaxed(Z[i], Z[j]) * inv_nm1;
            C[i * SA_N_STOCKS + j] = corr;
            C[j * SA_N_STOCKS + i] = corr;
            V[i * SA_N_STOCKS + j] = (i == j) ? 1.0f : 0.0f;
            V[j * SA_N_STOCKS + i] = (i == j) ? 1.0f : 0.0f;
        }
    }

    /* 3. Cyclic Jacobi eigensolver (6 sweeps) */
    for (int sweep = 0; sweep < 6; ++sweep) {
        for (int p = 0; p < SA_N_STOCKS - 1; ++p) {
            for (int q = p + 1; q < SA_N_STOCKS; ++q) {
                float apq = C[p * SA_N_STOCKS + q];
                if (fabsf(apq) < 1.0e-6f) continue;
                float app = C[p * SA_N_STOCKS + p];
                float aqq = C[q * SA_N_STOCKS + q];
                float tau = (aqq - app) / (2.0f * apq);
                float t_rot = (tau >= 0.0f)
                    ? (1.0f / (tau + sqrtf(1.0f + tau * tau)))
                    : (-1.0f / (-tau + sqrtf(1.0f + tau * tau)));
                float c_rot = 1.0f / sqrtf(1.0f + t_rot * t_rot);
                float s_rot = t_rot * c_rot;

                C[p * SA_N_STOCKS + p] = app - t_rot * apq;
                C[q * SA_N_STOCKS + q] = aqq + t_rot * apq;
                C[p * SA_N_STOCKS + q] = 0.0f;
                C[q * SA_N_STOCKS + p] = 0.0f;

                for (int r = 0; r < SA_N_STOCKS; ++r) {
                    if (r == p || r == q) continue;
                    float crp = C[r * SA_N_STOCKS + p];
                    float crq = C[r * SA_N_STOCKS + q];
                    float np = c_rot * crp - s_rot * crq;
                    float nq = s_rot * crp + c_rot * crq;
                    C[r * SA_N_STOCKS + p] = np; C[p * SA_N_STOCKS + r] = np;
                    C[r * SA_N_STOCKS + q] = nq; C[q * SA_N_STOCKS + r] = nq;
                }
                for (int r = 0; r < SA_N_STOCKS; ++r) {
                    float vrp = V[r * SA_N_STOCKS + p];
                    float vrq = V[r * SA_N_STOCKS + q];
                    V[r * SA_N_STOCKS + p] = c_rot * vrp - s_rot * vrq;
                    V[r * SA_N_STOCKS + q] = s_rot * vrp + c_rot * vrq;
                }
            }
        }
    }

    /* Select top K eigenportfolios */
    int used[SA_N_STOCKS];
    memset(used, 0, sizeof(used));
    int top_idx[SA_K_FACTORS];
    for (int k = 0; k < SA_K_FACTORS; ++k) {
        int best = -1;
        float best_val = -1.0e9f;
        for (int i = 0; i < SA_N_STOCKS; ++i) {
            if (!used[i] && C[i * SA_N_STOCKS + i] > best_val) {
                best_val = C[i * SA_N_STOCKS + i];
                best = i;
            }
        }
        used[best] = 1;
        top_idx[k] = best;
        out_res->top_eigenvals[k] = best_val;
    }

    /* 4. Construct eigenportfolio factor returns F[k][t] */
    float _Alignas(16) F[SA_K_FACTORS][SA_WIN_DAYS];
    for (int k = 0; k < SA_K_FACTORS; ++k) {
        int col = top_idx[k];
        float vsum = 0.0f;
        for (int i = 0; i < SA_N_STOCKS; ++i) vsum += V[i * SA_N_STOCKS + col];
        float sign = (vsum >= 0.0f) ? 1.0f : -1.0f;

        for (int t = 0; t < SA_WIN_DAYS; ++t) F[k][t] = 0.0f;
        for (int i = 0; i < SA_N_STOCKS; ++i) {
            float w = sign * V[i * SA_N_STOCKS + col] / sigma[i];
            v128_t vw = wasm_f32x4_splat(w);
            for (int t = 0; t < SA_WIN_DAYS; t += 4) {
                v128_t fvec = wasm_v128_load(&F[k][t]);
                v128_t rvec = wasm_v128_load(&R_win[i][t]);
                wasm_v128_store(&F[k][t], wasm_f32x4_relaxed_madd(vw, rvec, fvec));
            }
        }
    }

    /* Factor Gram matrix G = F * F^T */
    float Gram[SA_K_FACTORS][SA_K_FACTORS];
    for (int a = 0; a < SA_K_FACTORS; ++a) {
        for (int b = a; b < SA_K_FACTORS; ++b) {
            float g = dot_win_relaxed(F[a], F[b]);
            Gram[a][b] = g;
            Gram[b][a] = g;
        }
        Gram[a][a] += 1.0e-6f;
    }

    /* 5. Regress each stock onto top-K eigenportfolios & fit Ornstein-Uhlenbeck MLE */
    float m_raw[SA_N_STOCKS];
    float sig_eq[SA_N_STOCKS];
    float kappas[SA_N_STOCKS];
    float m_sum = 0.0f;

    for (int i = 0; i < SA_N_STOCKS; ++i) {
        float A_copy[SA_K_FACTORS][SA_K_FACTORS];
        float rhs[SA_K_FACTORS];
        float beta[SA_K_FACTORS];
        memcpy(A_copy, Gram, sizeof(Gram));
        for (int k = 0; k < SA_K_FACTORS; ++k) {
            rhs[k] = dot_win_relaxed(F[k], R_win[i]);
        }
        solve_linear_k(A_copy, rhs, beta);

        /* Residual cumulative process X(t) */
        float X[SA_WIN_DAYS];
        float cum = 0.0f;
        for (int t = 0; t < SA_WIN_DAYS; ++t) {
            float fit = 0.0f;
            for (int k = 0; k < SA_K_FACTORS; ++k) fit += beta[k] * F[k][t];
            cum += (R_win[i][t] - fit);
            X[t] = cum;
        }

        /* AR(1) MLE on X[0..W-2] -> X[1..W-1] */
        float sx = 0.0f, sy = 0.0f, sxx = 0.0f, sxy = 0.0f;
        const int M = SA_WIN_DAYS - 1;
        for (int t = 0; t < M; ++t) {
            float x = X[t];
            float y = X[t + 1];
            sx += x; sy += y; sxx += x * x; sxy += x * y;
        }
        float fm = (float)M;
        float mx = sx / fm;
        float my = sy / fm;
        float vxx = sxx - fm * mx * mx;
        float vxy = sxy - fm * mx * my;
        float b = (vxx > 1.0e-10f) ? (vxy / vxx) : 0.85f;
        if (b < 0.05f) b = 0.05f;
        if (b > 0.985f) b = 0.985f;
        float a = my - b * mx;

        float var_zeta = 0.0f;
        for (int t = 0; t < M; ++t) {
            float e = X[t + 1] - (a + b * X[t]);
            var_zeta += e * e;
        }
        var_zeta /= fm;

        kappas[i] = -logf(b) * 252.0f;
        float m_eq = a / (1.0f - b);
        float se = sqrtf(var_zeta / (1.0f - b * b));
        if (se < 1.0e-5f) se = 1.0e-5f;

        m_raw[i] = m_eq;
        sig_eq[i] = se;
        m_sum += m_eq;
    }

    float m_mean = m_sum / (float)SA_N_STOCKS;
    float kappa_sum = 0.0f;
    float abs_s_sum = 0.0f;
    float long_w[SA_N_STOCKS];
    float long_sum = 0.0f;
    float short_sum = 0.0f;
    int32_t signals = 0;

    for (int i = 0; i < SA_N_STOCKS; ++i) {
        float s_score = -(m_raw[i] - m_mean) / sig_eq[i];
        out_res->s_scores[i] = s_score;
        kappa_sum += kappas[i];
        abs_s_sum += fabsf(s_score);

        long_w[i] = 0.0f;
        if (kappas[i] > 8.4f) {
            if (s_score < -1.10f) {
                long_w[i] = 1.0f;
                long_sum += 1.0f;
                signals++;
            } else if (s_score > 1.10f) {
                long_w[i] = -1.0f;
                short_sum += 1.0f;
                signals++;
            }
        }
    }

    /* Out-of-sample next-day realized PnL in bps */
    float oos_pnl = 0.0f;
    if (t_start + SA_WIN_DAYS < SA_N_DAYS) {
        for (int i = 0; i < SA_N_STOCKS; ++i) {
            float w = 0.0f;
            if (long_w[i] > 0.0f && long_sum > 0.0f) w = 0.5f / long_sum;
            else if (long_w[i] < 0.0f && short_sum > 0.0f) w = -0.5f / short_sum;
            oos_pnl += w * returns_panel[i][t_start + SA_WIN_DAYS] * 10000.0f;
        }
    }

    out_res->mean_kappa = kappa_sum / (float)SA_N_STOCKS;
    out_res->mean_abs_sscore = abs_s_sum / (float)SA_N_STOCKS;
    out_res->long_exposure = long_sum;
    out_res->short_exposure = short_sum;
    out_res->oos_pnl_bps = oos_pnl;
    out_res->active_signals = signals;

    glorp_free(V);
    glorp_free(C);
}
