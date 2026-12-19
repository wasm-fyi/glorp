#include "kallisto.hpp"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static void run_em_loop(
    int n_tx,
    const EcMatrix *ec,
    const uint32_t *counts,
    const double *inv_eff_len,
    double *alpha,
    double *next_alpha,
    double *rate,
    double *ll_out,
    int *iters_out
) {
    double prev_ll = -1e18;
    int iters = 0;

    for (int it = 0; it < 120; it++) {
        iters = it + 1;

        /* Vectorized rate_t = alpha_t * inv_eff_len_t via Relaxed-SIMD */
        int t = 0;
        for (; t + 2 <= n_tx; t += 2) {
            v128_t va = wasm_v128_load(alpha + t);
            v128_t vi = wasm_v128_load(inv_eff_len + t);
            wasm_v128_store(rate + t, wasm_f64x2_mul(va, vi));
        }
        for (; t < n_tx; t++) {
            rate[t] = alpha[t] * inv_eff_len[t];
        }

        memset(next_alpha, 0, (size_t)n_tx * sizeof(double));
        double ll = 0.0;

        for (int e = 0; e < ec->n_ecs; e++) {
            uint32_t ce = counts[e];
            if (ce == 0u) continue;
            uint32_t rs = ec->ec_row_ptr[e];
            uint32_t re = ec->ec_row_ptr[e + 1];

            double denom = 0.0;
            for (uint32_t k = rs; k < re; k++) {
                denom += rate[ec->ec_tx_ids[k]];
            }
            if (denom > 1e-30) {
                double c_f = (double)ce;
                ll += c_f * log(denom);
                double w = c_f / denom;
                for (uint32_t k = rs; k < re; k++) {
                    uint16_t tid = ec->ec_tx_ids[k];
                    next_alpha[tid] += w * rate[tid];
                }
            }
        }

        /* Check relative change and copy next_alpha -> alpha (bulk-memory) */
        double max_diff = 0.0;
        for (int i = 0; i < n_tx; i++) {
            double d = fabs(next_alpha[i] - alpha[i]);
            if (alpha[i] > 1.0 && d / alpha[i] > max_diff) {
                max_diff = d / alpha[i];
            }
        }
        memcpy(alpha, next_alpha, (size_t)n_tx * sizeof(double));

        if (it > 15 && max_diff < 1e-4 && fabs(ll - prev_ll) < 1e-3) {
            prev_ll = ll;
            break;
        }
        prev_ll = ll;
    }

    *ll_out = prev_ll;
    *iters_out = iters;
}

static void compute_tpm_simd(int n_tx, const double *alpha, const double *inv_eff_len, double *rate, double *tpm) {
    v128_t v_sum = wasm_f64x2_splat(0.0);
    int t = 0;
    for (; t + 2 <= n_tx; t += 2) {
        v128_t va = wasm_v128_load(alpha + t);
        v128_t vi = wasm_v128_load(inv_eff_len + t);
        v128_t vr = wasm_f64x2_mul(va, vi);
        wasm_v128_store(rate + t, vr);
        v_sum = wasm_f64x2_add(v_sum, vr);
    }
    double stmp[2];
    wasm_v128_store(stmp, v_sum);
    double sum_r = stmp[0] + stmp[1];
    for (; t < n_tx; t++) {
        rate[t] = alpha[t] * inv_eff_len[t];
        sum_r += rate[t];
    }

    double scale = (sum_r > 1e-30) ? (1000000.0 / sum_r) : 0.0;
    v128_t v_scale = wasm_f64x2_splat(scale);
    for (t = 0; t + 2 <= n_tx; t += 2) {
        v128_t vr = wasm_v128_load(rate + t);
        wasm_v128_store(tpm + t, wasm_f64x2_mul(vr, v_scale));
    }
    for (; t < n_tx; t++) {
        tpm[t] = rate[t] * scale;
    }
}

/* Knuth Poisson sampler for bootstrap resampling of Equivalence Class counts */
static uint32_t sample_poisson(double lambda, uint64_t *rng) {
    if (lambda <= 0.0) return 0u;
    if (lambda > 25.0) {
        /* Normal approximation for large EC counts */
        double u1 = (double)((glorp_splitmix64(rng) >> 11) + 1ULL) * (1.0 / 9007199254740993.0);
        double u2 = (double)(glorp_splitmix64(rng) >> 11) * (1.0 / 9007199254740992.0);
        double z = sqrt(-2.0 * log(u1)) * cos(2.0 * M_PI * u2);
        double v = lambda + sqrt(lambda) * z + 0.5;
        return (v < 0.0) ? 0u : (uint32_t)v;
    }
    double L = exp(-lambda);
    uint32_t k = 0;
    double p = 1.0;
    do {
        k++;
        double u = (double)(glorp_splitmix64(rng) >> 11) * (1.0 / 9007199254740992.0);
        p *= u;
    } while (p > L);
    return k - 1u;
}

QuantResult *run_kallisto_em_and_bootstrap(
    const TranscriptomeData *td,
    const EcMatrix *ec,
    uint64_t *rng
) {
    int n_tx = td->n_tx;
    double *eff_len = (double *)glorp_malloc((size_t)n_tx * sizeof(double));
    double *inv_eff = (double *)glorp_malloc((size_t)n_tx * sizeof(double));
    double *alpha   = (double *)glorp_malloc((size_t)n_tx * sizeof(double));
    double *next_a  = (double *)glorp_malloc((size_t)n_tx * sizeof(double));
    double *rate    = (double *)glorp_malloc((size_t)n_tx * sizeof(double));
    double *tpm     = (double *)glorp_malloc((size_t)n_tx * sizeof(double));

    for (int t = 0; t < n_tx; t++) {
        double raw_l = (double)td->txs[t].seq_len;
        /* Effective length with GC-bias correction */
        double gc_dev = (double)td->txs[t].gc_frac - 0.5;
        double gc_bias = 1.0 - 0.15 * gc_dev * gc_dev;
        double el = (raw_l - ec->mean_frag_len + 1.0) * gc_bias;
        if (el < 20.0) el = 20.0;
        eff_len[t] = el;
        inv_eff[t] = 1.0 / el;
        alpha[t] = 1.0;
    }

    double final_ll = 0.0;
    int em_iters = 0;
    run_em_loop(n_tx, ec, ec->ec_counts, inv_eff, alpha, next_a, rate, &final_ll, &em_iters);
    compute_tpm_simd(n_tx, alpha, inv_eff, rate, tpm);

    /* 20-round bootstrap uncertainty quantification */
    const int n_boot = 20;
    double *boot_sum  = (double *)glorp_calloc((size_t)n_tx, sizeof(double));
    double *boot_sum2 = (double *)glorp_calloc((size_t)n_tx, sizeof(double));
    double *b_alpha   = (double *)glorp_malloc((size_t)n_tx * sizeof(double));
    double *b_tpm     = (double *)glorp_malloc((size_t)n_tx * sizeof(double));
    uint32_t *b_cnts  = (uint32_t *)glorp_malloc((size_t)ec->n_ecs * sizeof(uint32_t));

    for (int b = 0; b < n_boot; b++) {
        for (int e = 0; e < ec->n_ecs; e++) {
            b_cnts[e] = sample_poisson((double)ec->ec_counts[e], rng);
        }
        for (int t = 0; t < n_tx; t++) b_alpha[t] = 1.0;
        double bll = 0.0;
        int biters = 0;
        run_em_loop(n_tx, ec, b_cnts, inv_eff, b_alpha, next_a, rate, &bll, &biters);
        compute_tpm_simd(n_tx, b_alpha, inv_eff, rate, b_tpm);

        /* Relaxed-SIMD FMA accumulation for bootstrap mean and sum-of-squares */
        int t = 0;
        for (; t + 2 <= n_tx; t += 2) {
            v128_t vt = wasm_v128_load(b_tpm + t);
            v128_t vs = wasm_v128_load(boot_sum + t);
            v128_t v2 = wasm_v128_load(boot_sum2 + t);
            wasm_v128_store(boot_sum + t, wasm_f64x2_add(vs, vt));
            wasm_v128_store(boot_sum2 + t, wasm_f64x2_relaxed_madd(vt, vt, v2));
        }
        for (; t < n_tx; t++) {
            boot_sum[t] += b_tpm[t];
            boot_sum2[t] += b_tpm[t] * b_tpm[t];
        }
    }

    double *boot_mean = (double *)glorp_malloc((size_t)n_tx * sizeof(double));
    double *boot_sd   = (double *)glorp_malloc((size_t)n_tx * sizeof(double));
    double inv_b = 1.0 / (double)n_boot;
    for (int t = 0; t < n_tx; t++) {
        double m = boot_sum[t] * inv_b;
        double v = boot_sum2[t] * inv_b - m * m;
        boot_mean[t] = m;
        boot_sd[t] = sqrt(v > 0.0 ? v : 0.0);
    }

    /* Compute Pearson correlation r between log1p(true_tpm) and log1p(est_tpm) */
    double mx = 0.0, my = 0.0;
    for (int t = 0; t < n_tx; t++) {
        mx += log(1.0 + (double)td->txs[t].true_tpm);
        my += log(1.0 + tpm[t]);
    }
    mx /= (double)n_tx;
    my /= (double)n_tx;
    double sxx = 0.0, syy = 0.0, sxy = 0.0;
    for (int t = 0; t < n_tx; t++) {
        double dx = log(1.0 + (double)td->txs[t].true_tpm) - mx;
        double dy = log(1.0 + tpm[t]) - my;
        sxx += dx * dx;
        syy += dy * dy;
        sxy += dx * dy;
    }
    double pearson_r = (sxx > 1e-12 && syy > 1e-12) ? (sxy / sqrt(sxx * syy)) : 0.0;

    glorp_free(inv_eff);
    glorp_free(next_a);
    glorp_free(rate);
    glorp_free(boot_sum);
    glorp_free(boot_sum2);
    glorp_free(b_alpha);
    glorp_free(b_tpm);
    glorp_free(b_cnts);

    QuantResult *qr = (QuantResult *)glorp_calloc(1, sizeof(QuantResult));
    qr->est_counts = alpha;
    qr->tpm = tpm;
    qr->boot_tpm_mean = boot_mean;
    qr->boot_tpm_sd = boot_sd;
    qr->eff_lengths = eff_len;
    qr->final_ll = final_ll;
    qr->em_iters = em_iters;
    qr->pearson_tpm_r = pearson_r;
    return qr;
}
