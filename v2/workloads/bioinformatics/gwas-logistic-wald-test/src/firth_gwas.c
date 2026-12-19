#include "firth_gwas.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static inline double u01(uint64_t* st) {
    return (double)(glorp_splitmix64(st) >> 11) * (1.0 / 9007199254740992.0);
}

static double normal_sample(uint64_t* st) {
    // Irwin-Hall / CLT sum of 12 uniforms - 6.0 (pure, bounded, fast)
    double s = 0.0;
    for (int i = 0; i < 12; ++i) s += u01(st);
    return s - 6.0;
}

// Pure erfc(x) for x >= 0 (Abramowitz & Stegun + asymptotic tail for large Z)
static double pure_neg_log10_two_sided_p(double z_abs) {
    // Compute -log10(2 * Phi(-|z|)) = -log10(erfc(|z| / sqrt(2)))
    const double inv_sqrt2 = 0.70710678118654752440;
    const double inv_ln10 = 0.43429448190325182765;
    double x = z_abs * inv_sqrt2;
    if (x < 0.0) x = -x;
    if (x < 4.5) {
        double t = 1.0 / (1.0 + 0.3275911 * x);
        double poly = t * (0.254829592 + t * (-0.284496736 + t * (1.421413741 + t * (-1.453152027 + t * 1.061405429))));
        double p = poly * exp(-x * x);
        if (p < 1e-300) p = 1e-300;
        return -log(p) * inv_ln10;
    } else {
        // Asymptotic expansion: erfc(x) ~ exp(-x^2) / (sqrt(pi)*x) * (1 - 1/(2x^2) + 3/(4x^4))
        double x2 = x * x;
        double corr = 1.0 - 0.5 / x2 + 0.75 / (x2 * x2);
        if (corr < 0.1) corr = 0.1;
        double log_p = -x2 - log(1.7724538509055160273 * x) + log(corr);
        return -log_p * inv_ln10;
    }
}

GwasCohort* generate_gwas_cohort(uint64_t seed) {
    GwasCohort* c = (GwasCohort*)glorp_calloc(1, sizeof(GwasCohort));

    // Covariates: intercept, age_std, sex_centered, pc1
    for (int i = 0; i < GWAS_N; ++i) {
        c->cov[0][i] = 1.0;
        c->cov[1][i] = normal_sample(&seed);
        c->cov[2][i] = (u01(&seed) < 0.52) ? 0.5 : -0.5;
        c->cov[3][i] = normal_sample(&seed) * 0.85;
    }

    // Generate M SNPs with varying MAF (including rare variants for Firth) and LD blocks
    for (int m = 0; m < GWAS_M; ++m) {
        double maf;
        if (m % 11 == 0) {
            maf = 0.008 + 0.012 * u01(&seed); // rare variant (tests Firth bias reduction)
        } else if (m % 5 == 0) {
            maf = 0.02 + 0.06 * u01(&seed);
        } else {
            maf = 0.08 + 0.37 * u01(&seed);
        }

        for (int i = 0; i < GWAS_N; ++i) {
            // HWE genotype with slight PC1 stratification + imputation uncertainty
            double p_i = maf + 0.03 * c->cov[3][i];
            if (p_i < 0.002) p_i = 0.002;
            if (p_i > 0.495) p_i = 0.495;
            double a1 = (u01(&seed) < p_i) ? 1.0 : 0.0;
            double a2 = (u01(&seed) < p_i) ? 1.0 : 0.0;
            double dos = a1 + a2;
            // Add small dosage uncertainty if heterozygote-like or imputed
            if (m & 1) {
                dos += 0.04 * (u01(&seed) - 0.5);
                if (dos < 0.0) dos = 0.0;
                if (dos > 2.0) dos = 2.0;
            }
            c->genotypes[m][i] = dos;
        }
    }

    // Generate binary phenotype y driven by covariates + 4 causal SNPs (indices 12, 47, 103, 165)
    for (int i = 0; i < GWAS_N; ++i) {
        double eta = -0.55
            + 0.35 * c->cov[1][i]
            - 0.28 * c->cov[2][i]
            + 0.42 * c->cov[3][i]
            + 0.72 * c->genotypes[12][i]
            - 0.65 * c->genotypes[47][i]
            + 0.85 * c->genotypes[103][i]
            + 1.15 * c->genotypes[165][i];
        double prob = 1.0 / (1.0 + exp(-eta));
        c->y[i] = (u01(&seed) < prob) ? 1.0 : 0.0;
    }

    return c;
}

static int cholesky_5x5(const double A[GWAS_P][GWAS_P], double L[GWAS_P][GWAS_P]) {
    for (int i = 0; i < GWAS_P; ++i) {
        for (int j = 0; j < GWAS_P; ++j) L[i][j] = 0.0;
    }
    for (int i = 0; i < GWAS_P; ++i) {
        for (int j = 0; j <= i; ++j) {
            double sum = A[i][j];
            for (int k = 0; k < j; ++k) {
                sum -= L[i][k] * L[j][k];
            }
            if (i == j) {
                if (sum <= 1e-12) return 0;
                L[i][j] = sqrt(sum);
            } else {
                L[i][j] = sum / L[j][j];
            }
        }
    }
    return 1;
}

static void invert_from_cholesky(const double L[GWAS_P][GWAS_P], double inv[GWAS_P][GWAS_P]) {
    double y[GWAS_P];
    for (int col = 0; col < GWAS_P; ++col) {
        for (int i = 0; i < GWAS_P; ++i) {
            double s = (i == col) ? 1.0 : 0.0;
            for (int k = 0; k < i; ++k) s -= L[i][k] * y[k];
            y[i] = s / L[i][i];
        }
        for (int i = GWAS_P - 1; i >= 0; --i) {
            double s = y[i];
            for (int k = i + 1; k < GWAS_P; ++k) s -= L[k][i] * inv[k][col];
            inv[i][col] = s / L[i][i];
        }
    }
}

static inline double hsum_f64x2(v128_t v) {
    return wasm_f64x2_extract_lane(v, 0) + wasm_f64x2_extract_lane(v, 1);
}

static void eval_model_simd(
    const double* X[GWAS_P],
    const double* y,
    const double beta[GWAS_P],
    double* mu,
    double* w,
    double info[GWAS_P][GWAS_P],
    double* out_loglik
) {
    v128_t vb0 = wasm_f64x2_splat(beta[0]);
    v128_t vb1 = wasm_f64x2_splat(beta[1]);
    v128_t vb2 = wasm_f64x2_splat(beta[2]);
    v128_t vb3 = wasm_f64x2_splat(beta[3]);
    v128_t vb4 = wasm_f64x2_splat(beta[4]);
    v128_t vone = wasm_f64x2_splat(1.0);

    double ll = 0.0;
    for (int i = 0; i < GWAS_N; i += 2) {
        v128_t x0 = wasm_v128_load(&X[0][i]);
        v128_t x1 = wasm_v128_load(&X[1][i]);
        v128_t x2 = wasm_v128_load(&X[2][i]);
        v128_t x3 = wasm_v128_load(&X[3][i]);
        v128_t x4 = wasm_v128_load(&X[4][i]);

        v128_t eta = wasm_f64x2_add(
            wasm_f64x2_add(wasm_f64x2_mul(vb0, x0), wasm_f64x2_mul(vb1, x1)),
            wasm_f64x2_add(
                wasm_f64x2_add(wasm_f64x2_mul(vb2, x2), wasm_f64x2_mul(vb3, x3)),
                wasm_f64x2_mul(vb4, x4)
            )
        );
        double e0 = wasm_f64x2_extract_lane(eta, 0);
        double e1 = wasm_f64x2_extract_lane(eta, 1);
        if (e0 > 20.0) e0 = 20.0; else if (e0 < -20.0) e0 = -20.0;
        if (e1 > 20.0) e1 = 20.0; else if (e1 < -20.0) e1 = -20.0;

        double m0 = 1.0 / (1.0 + exp(-e0));
        double m1 = 1.0 / (1.0 + exp(-e1));
        v128_t vm = wasm_f64x2_make(m0, m1);
        v128_t vw = wasm_f64x2_mul(vm, wasm_f64x2_sub(vone, vm));
        wasm_v128_store(&mu[i], vm);
        wasm_v128_store(&w[i], vw);

        ll += y[i] * e0 - log(1.0 + exp(e0));
        ll += y[i + 1] * e1 - log(1.0 + exp(e1));
    }
    *out_loglik = ll;

    for (int j = 0; j < GWAS_P; ++j) {
        for (int k = j; k < GWAS_P; ++k) {
            v128_t acc = wasm_f64x2_splat(0.0);
            const double* xj = X[j];
            const double* xk = X[k];
            for (int i = 0; i < GWAS_N; i += 2) {
                v128_t vw = wasm_v128_load(&w[i]);
                v128_t vxj = wasm_v128_load(&xj[i]);
                v128_t vxk = wasm_v128_load(&xk[i]);
                acc = wasm_f64x2_add(acc, wasm_f64x2_mul(vw, wasm_f64x2_mul(vxj, vxk)));
            }
            double s = hsum_f64x2(acc);
            info[j][k] = s;
            info[k][j] = s;
        }
        info[j][j] += 1e-8; // tiny ridge guard for extreme rank-deficiency
    }
}

__attribute__((noinline))
SnpWaldResult fit_firth_logistic_snp(const GwasCohort* cohort, int snp_idx) {
    const double* X[GWAS_P] = {
        cohort->cov[0],
        cohort->cov[1],
        cohort->cov[2],
        cohort->cov[3],
        cohort->genotypes[snp_idx]
    };

    double mu[GWAS_N];
    double w[GWAS_N];
    double info[GWAS_P][GWAS_P];
    double L[GWAS_P][GWAS_P];
    double invI[GWAS_P][GWAS_P];
    double beta[GWAS_P] = {0.0, 0.0, 0.0, 0.0, 0.0};

    double ll = 0.0;
    eval_model_simd(X, cohort->y, beta, mu, w, info, &ll);
    cholesky_5x5(info, L);
    double log_det = 0.0;
    for (int k = 0; k < GWAS_P; ++k) log_det += 2.0 * log(L[k][k]);
    double pen_ll = ll + 0.5 * log_det;

    int iters = 0;
    int converged = 0;
    const int max_iters = 25;

    for (int it = 0; it < max_iters; ++it) {
        iters = it + 1;
        invert_from_cholesky(L, invI);

        // Compute hat-matrix diagonal h_i = w_i * x_i^T * invI * x_i and Firth modified score
        double score[GWAS_P] = {0.0, 0.0, 0.0, 0.0, 0.0};
        v128_t vs0 = wasm_f64x2_splat(0.0);
        v128_t vs1 = wasm_f64x2_splat(0.0);
        v128_t vs2 = wasm_f64x2_splat(0.0);
        v128_t vs3 = wasm_f64x2_splat(0.0);
        v128_t vs4 = wasm_f64x2_splat(0.0);
        v128_t vhalf = wasm_f64x2_splat(0.5);

        for (int i = 0; i < GWAS_N; i += 2) {
            v128_t x0 = wasm_v128_load(&X[0][i]);
            v128_t x1 = wasm_v128_load(&X[1][i]);
            v128_t x2 = wasm_v128_load(&X[2][i]);
            v128_t x3 = wasm_v128_load(&X[3][i]);
            v128_t x4 = wasm_v128_load(&X[4][i]);

            // q_i = x_i^T invI x_i via matrix-vector multiply
            const v128_t xv[GWAS_P] = {x0, x1, x2, x3, x4};
            v128_t quad = wasm_f64x2_splat(0.0);
            for (int r = 0; r < GWAS_P; ++r) {
                v128_t row_dot = wasm_f64x2_splat(0.0);
                for (int c = 0; c < GWAS_P; ++c) {
                    row_dot = wasm_f64x2_add(row_dot, wasm_f64x2_mul(wasm_f64x2_splat(invI[r][c]), xv[c]));
                }
                quad = wasm_f64x2_add(quad, wasm_f64x2_mul(xv[r], row_dot));
            }
            v128_t vw = wasm_v128_load(&w[i]);
            v128_t vh = wasm_f64x2_mul(vw, quad);

            v128_t vy = wasm_v128_load(&cohort->y[i]);
            v128_t vmu = wasm_v128_load(&mu[i]);
            // residual = (y - mu) + h * (0.5 - mu)
            v128_t res = wasm_f64x2_add(
                wasm_f64x2_sub(vy, vmu),
                wasm_f64x2_mul(vh, wasm_f64x2_sub(vhalf, vmu))
            );

            vs0 = wasm_f64x2_add(vs0, wasm_f64x2_mul(x0, res));
            vs1 = wasm_f64x2_add(vs1, wasm_f64x2_mul(x1, res));
            vs2 = wasm_f64x2_add(vs2, wasm_f64x2_mul(x2, res));
            vs3 = wasm_f64x2_add(vs3, wasm_f64x2_mul(x3, res));
            vs4 = wasm_f64x2_add(vs4, wasm_f64x2_mul(x4, res));
        }

        score[0] = hsum_f64x2(vs0);
        score[1] = hsum_f64x2(vs1);
        score[2] = hsum_f64x2(vs2);
        score[3] = hsum_f64x2(vs3);
        score[4] = hsum_f64x2(vs4);

        double delta[GWAS_P];
        double max_step = 0.0;
        for (int j = 0; j < GWAS_P; ++j) {
            double d = 0.0;
            for (int k = 0; k < GWAS_P; ++k) d += invI[j][k] * score[k];
            delta[j] = d;
            double ad = fabs(d);
            if (ad > max_step) max_step = ad;
        }
        if (max_step > 2.5) {
            double s = 2.5 / max_step;
            for (int j = 0; j < GWAS_P; ++j) delta[j] *= s;
        }

        if (max_step < 1e-6) {
            converged = 1;
            break;
        }

        // Backtracking step-halving line search on penalized log-likelihood
        double step_scale = 1.0;
        double candidate[GWAS_P];
        int accepted = 0;
        for (int hs = 0; hs < 6; ++hs) {
            for (int j = 0; j < GWAS_P; ++j) candidate[j] = beta[j] + step_scale * delta[j];
            eval_model_simd(X, cohort->y, candidate, mu, w, info, &ll);
            if (cholesky_5x5(info, L)) {
                double ld = 0.0;
                for (int k = 0; k < GWAS_P; ++k) ld += 2.0 * log(L[k][k]);
                double cand_pen = ll + 0.5 * ld;
                if (cand_pen >= pen_ll - 1e-7) {
                    for (int j = 0; j < GWAS_P; ++j) beta[j] = candidate[j];
                    pen_ll = cand_pen;
                    accepted = 1;
                    break;
                }
            }
            step_scale *= 0.5;
        }
        if (!accepted) {
            for (int j = 0; j < GWAS_P; ++j) beta[j] += 0.1 * delta[j];
            eval_model_simd(X, cohort->y, beta, mu, w, info, &ll);
            cholesky_5x5(info, L);
            double ld = 0.0;
            for (int k = 0; k < GWAS_P; ++k) ld += 2.0 * log(L[k][k]);
            pen_ll = ll + 0.5 * ld;
        }
    }

    invert_from_cholesky(L, invI);
    double se = sqrt(invI[4][4] > 1e-12 ? invI[4][4] : 1e-12);
    double z = beta[4] / se;
    double chi2 = z * z;
    double nlp = pure_neg_log10_two_sided_p(fabs(z));

    SnpWaldResult res;
    res.beta = beta[4];
    res.se = se;
    res.wald_chi2 = chi2;
    res.neg_log10_p = nlp;
    res.iters = iters;
    res.converged = converged;
    return res;
}

static void sort_doubles(double* arr, int n) {
    for (int i = 1; i < n; ++i) {
        double key = arr[i];
        int j = i - 1;
        while (j >= 0 && arr[j] > key) {
            arr[j + 1] = arr[j];
            --j;
        }
        arr[j + 1] = key;
    }
}

GwasSummary run_gwas_scan(const GwasCohort* cohort, SnpWaldResult* out_results) {
    GwasSummary sum;
    memset(&sum, 0, sizeof(sum));

    double chi2_vals[GWAS_M];
    for (int m = 0; m < GWAS_M; m += 4) {
        float nlp4[4];
        for (int k = 0; k < 4; ++k) {
            out_results[m + k] = fit_firth_logistic_snp(cohort, m + k);
            chi2_vals[m + k] = out_results[m + k].wald_chi2;
            nlp4[k] = (float)out_results[m + k].neg_log10_p;
            if (out_results[m + k].neg_log10_p > 3.30103) {
                ++sum.significant_hits;
            }
        }
        // Saturating float-to-int SIMD (nontrapping-fptoint) for Manhattan histogram binning
        v128_t vnlp = wasm_f32x4_make(nlp4[0], nlp4[1], nlp4[2], nlp4[3]);
        v128_t vbins = wasm_i32x4_trunc_sat_f32x4(vnlp);
        int32_t b[4];
        wasm_v128_store(b, vbins);
        for (int k = 0; k < 4; ++k) {
            int idx = b[k];
            if (idx < 0) idx = 0;
            if (idx > 7) idx = 7;
            ++sum.manhattan_bins[idx];
        }
    }

    sort_doubles(chi2_vals, GWAS_M);
    double median_chi2 = 0.5 * (chi2_vals[GWAS_M / 2 - 1] + chi2_vals[GWAS_M / 2]);
    sum.lambda_gc = median_chi2 / 0.454936423119572;
    return sum;
}
