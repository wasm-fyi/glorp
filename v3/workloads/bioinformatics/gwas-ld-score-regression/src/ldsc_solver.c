#include "ldsc.h"
#include <math.h>
#include <wasm_simd128.h>

static inline double dot_f32_relaxed_simd(const float *a, const float *b, int n) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    for (int i = 0; i < n; i += 4) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        acc = wasm_f32x4_relaxed_madd(va, vb, acc);
    }
    float tmp[4];
    wasm_v128_store(tmp, acc);
    return (double)tmp[0] + (double)tmp[1] + (double)tmp[2] + (double)tmp[3];
}

void compute_ld_scores_simd(LdscPanel *panel) {
    const double inv_n = 1.0 / (double)LDSC_N_REF;
    const double bias_adj = 1.0 / (double)(LDSC_N_REF - 2);

    for (int j = 0; j < LDSC_M; j++) {
        int chr = panel->chrom_id[j];
        int lo = j - LDSC_LD_WIN;
        int hi = j + LDSC_LD_WIN;
        if (lo < 0) lo = 0;
        if (hi >= LDSC_M) hi = LDSC_M - 1;

        const float *zj = panel->geno_z + (size_t)j * LDSC_N_REF;
        double l_score = 0.0;
        for (int k = lo; k <= hi; k++) {
            if (panel->chrom_id[k] != chr) continue;
            const float *zk = panel->geno_z + (size_t)k * LDSC_N_REF;
            double r = dot_f32_relaxed_simd(zj, zk, LDSC_N_REF) * inv_n;
            double r2 = r * r;
            /* Bulik-Sullivan unbiased r^2 estimator: r^2_adj = r^2 - (1 - r^2)/(N - 2) */
            double r2_unbiased = r2 - (1.0 - r2) * bias_adj;
            l_score += r2_unbiased;
        }
        panel->ld_scores[j] = (l_score > 1.0) ? l_score : 1.0;
    }
}

__attribute__((noinline))
WlsPair solve_wls_2x2(double s_xx, double s_x1, double s_11, double s_xy, double s_1y) {
    double det = s_xx * s_11 - s_x1 * s_x1;
    WlsPair out;
    if (fabs(det) < 1e-18) {
        out.slope = 0.0;
        out.intercept = 1.0;
        return out;
    }
    out.slope = (s_xy * s_11 - s_1y * s_x1) / det;
    out.intercept = (s_xx * s_1y - s_x1 * s_xy) / det;
    return out;
}

static void sort_doubles(double *arr, int n) {
    for (int i = 1; i < n; i++) {
        double key = arr[i];
        int j = i - 1;
        while (j >= 0 && arr[j] > key) {
            arr[j + 1] = arr[j];
            j--;
        }
        arr[j + 1] = key;
    }
}

static void accumulate_suff_stats_simd(
    const double *x,
    const double *y,
    const double *w,
    int start,
    int end,
    double *out_xx,
    double *out_x1,
    double *out_11,
    double *out_xy,
    double *out_1y
) {
    v128_t v_xx = wasm_f64x2_splat(0.0);
    v128_t v_x1 = wasm_f64x2_splat(0.0);
    v128_t v_11 = wasm_f64x2_splat(0.0);
    v128_t v_xy = wasm_f64x2_splat(0.0);
    v128_t v_1y = wasm_f64x2_splat(0.0);

    int i = start;
    for (; i + 2 <= end; i += 2) {
        v128_t vx = wasm_v128_load(x + i);
        v128_t vy = wasm_v128_load(y + i);
        v128_t vw = wasm_v128_load(w + i);
        v128_t vwx = wasm_f64x2_mul(vw, vx);

        v_xx = wasm_f64x2_relaxed_madd(vwx, vx, v_xx);
        v_x1 = wasm_f64x2_add(v_x1, vwx);
        v_11 = wasm_f64x2_add(v_11, vw);
        v_xy = wasm_f64x2_relaxed_madd(vwx, vy, v_xy);
        v_1y = wasm_f64x2_relaxed_madd(vw, vy, v_1y);
    }

    double t[2];
    wasm_v128_store(t, v_xx); double xx = t[0] + t[1];
    wasm_v128_store(t, v_x1); double x1 = t[0] + t[1];
    wasm_v128_store(t, v_11); double s11 = t[0] + t[1];
    wasm_v128_store(t, v_xy); double xy = t[0] + t[1];
    wasm_v128_store(t, v_1y); double s1y = t[0] + t[1];

    for (; i < end; i++) {
        double wx = w[i] * x[i];
        xx += wx * x[i];
        x1 += wx;
        s11 += w[i];
        xy += wx * y[i];
        s1y += w[i] * y[i];
    }

    *out_xx = xx;
    *out_x1 = x1;
    *out_11 = s11;
    *out_xy = xy;
    *out_1y = s1y;
}

LdscUnivariateResult run_univariate_ldsc(const LdscPanel *panel, const double *z_vec, double n_gwas) {
    double *chi2 = (double *)glorp_malloc(LDSC_M * sizeof(double));
    double *chi2_sorted = (double *)glorp_malloc(LDSC_M * sizeof(double));
    double *w_step1 = (double *)glorp_malloc(LDSC_M * sizeof(double));
    double *w_step2 = (double *)glorp_malloc(LDSC_M * sizeof(double));

    double sum_chi2 = 0.0;
    for (int j = 0; j < LDSC_M; j++) {
        double c = z_vec[j] * z_vec[j];
        chi2[j] = c;
        chi2_sorted[j] = c;
        sum_chi2 += c;
    }
    sort_doubles(chi2_sorted, LDSC_M);
    double med_chi2 = 0.5 * (chi2_sorted[LDSC_M / 2 - 1] + chi2_sorted[LDSC_M / 2]);
    double mean_chi2 = sum_chi2 / (double)LDSC_M;
    double lambda_gc = med_chi2 / 0.454936423119572;

    /* Step 1: IRWLS on chi2 < 30 to estimate stratification intercept & step-1 weights */
    double h2_est = (mean_chi2 - 1.0) > 0.0 ? (mean_chi2 - 1.0) * 0.5 : 0.1;
    WlsPair step1_fit = { 0.0, 1.0 };

    for (int iter = 0; iter < 3; iter++) {
        double s_xx = 0.0, s_x1 = 0.0, s_11 = 0.0, s_xy = 0.0, s_1y = 0.0;
        for (int j = 0; j < LDSC_M; j++) {
            if (chi2[j] >= 30.0) {
                w_step1[j] = 0.0;
                continue;
            }
            double l = panel->ld_scores[j];
            double pred = 1.0 + (n_gwas * h2_est * l) / (double)LDSC_M;
            double w = 1.0 / (l * pred * pred);
            w_step1[j] = w;
            s_xx += w * l * l;
            s_x1 += w * l;
            s_11 += w;
            s_xy += w * l * chi2[j];
            s_1y += w * chi2[j];
        }
        step1_fit = solve_wls_2x2(s_xx, s_x1, s_11, s_xy, s_1y);
        double new_h2 = step1_fit.slope * ((double)LDSC_M / n_gwas);
        if (new_h2 > 0.001 && new_h2 < 1.0) {
            h2_est = new_h2;
        }
    }

    /* Compute Step 1 intercept jackknife SE over LDSC_N_BLOCKS genomic blocks */
    double blk_xx[LDSC_N_BLOCKS], blk_x1[LDSC_N_BLOCKS], blk_11[LDSC_N_BLOCKS];
    double blk_xy[LDSC_N_BLOCKS], blk_1y[LDSC_N_BLOCKS];
    double tot_xx = 0.0, tot_x1 = 0.0, tot_11 = 0.0, tot_xy = 0.0, tot_1y = 0.0;
    int blk_sz = LDSC_M / LDSC_N_BLOCKS;

    for (int b = 0; b < LDSC_N_BLOCKS; b++) {
        int s = b * blk_sz;
        int e = (b == LDSC_N_BLOCKS - 1) ? LDSC_M : (s + blk_sz);
        accumulate_suff_stats_simd(
            panel->ld_scores, chi2, w_step1, s, e,
            &blk_xx[b], &blk_x1[b], &blk_11[b], &blk_xy[b], &blk_1y[b]
        );
        tot_xx += blk_xx[b];
        tot_x1 += blk_x1[b];
        tot_11 += blk_11[b];
        tot_xy += blk_xy[b];
        tot_1y += blk_1y[b];
    }

    double j_int_vals[LDSC_N_BLOCKS];
    double j_int_mean = 0.0;
    for (int b = 0; b < LDSC_N_BLOCKS; b++) {
        WlsPair loo = solve_wls_2x2(
            tot_xx - blk_xx[b], tot_x1 - blk_x1[b], tot_11 - blk_11[b],
            tot_xy - blk_xy[b], tot_1y - blk_1y[b]
        );
        j_int_vals[b] = loo.intercept;
        j_int_mean += loo.intercept;
    }
    j_int_mean /= (double)LDSC_N_BLOCKS;
    double var_int = 0.0;
    for (int b = 0; b < LDSC_N_BLOCKS; b++) {
        double d = j_int_vals[b] - j_int_mean;
        var_int += d * d;
    }
    double intercept_se = sqrt(((double)(LDSC_N_BLOCKS - 1) / (double)LDSC_N_BLOCKS) * var_int);

    /* Step 2: Constrained-intercept WLS on ALL SNPs for h^2 and block-jackknife SE(h^2) */
    double fixed_int = step1_fit.intercept;
    for (int j = 0; j < LDSC_M; j++) {
        double l = panel->ld_scores[j];
        double pred = 1.0 + (n_gwas * h2_est * l) / (double)LDSC_M;
        w_step2[j] = 1.0 / (l * pred * pred);
    }

    double *y_adj = (double *)glorp_malloc(LDSC_M * sizeof(double));
    for (int j = 0; j < LDSC_M; j++) {
        y_adj[j] = chi2[j] - fixed_int;
    }

    tot_xx = 0.0; tot_xy = 0.0;
    for (int b = 0; b < LDSC_N_BLOCKS; b++) {
        int s = b * blk_sz;
        int e = (b == LDSC_N_BLOCKS - 1) ? LDSC_M : (s + blk_sz);
        accumulate_suff_stats_simd(
            panel->ld_scores, y_adj, w_step2, s, e,
            &blk_xx[b], &blk_x1[b], &blk_11[b], &blk_xy[b], &blk_1y[b]
        );
        tot_xx += blk_xx[b];
        tot_xy += blk_xy[b];
    }

    double slope_full = (tot_xx > 1e-18) ? (tot_xy / tot_xx) : 0.0;
    double h2_final = slope_full * ((double)LDSC_M / n_gwas);

    double j_h2_vals[LDSC_N_BLOCKS];
    double j_h2_mean = 0.0;
    for (int b = 0; b < LDSC_N_BLOCKS; b++) {
        double loo_xx = tot_xx - blk_xx[b];
        double loo_xy = tot_xy - blk_xy[b];
        double loo_h2 = (loo_xx > 1e-18) ? ((loo_xy / loo_xx) * ((double)LDSC_M / n_gwas)) : h2_final;
        j_h2_vals[b] = loo_h2;
        j_h2_mean += loo_h2;
    }
    j_h2_mean /= (double)LDSC_N_BLOCKS;
    double var_h2 = 0.0;
    for (int b = 0; b < LDSC_N_BLOCKS; b++) {
        double d = j_h2_vals[b] - j_h2_mean;
        var_h2 += d * d;
    }
    double h2_se = sqrt(((double)(LDSC_N_BLOCKS - 1) / (double)LDSC_N_BLOCKS) * var_h2);

    LdscUnivariateResult res;
    res.h2 = h2_final;
    res.h2_se = h2_se;
    res.intercept = fixed_int;
    res.intercept_se = intercept_se;
    res.lambda_gc = lambda_gc;
    res.mean_chisq = mean_chi2;
    res.attenuation_ratio = (fabs(mean_chi2 - 1.0) > 1e-6) ? ((fixed_int - 1.0) / (mean_chi2 - 1.0)) : 0.0;
    res.z_h2 = (h2_se > 1e-9) ? (h2_final / h2_se) : 0.0;

    glorp_free(chi2);
    glorp_free(chi2_sorted);
    glorp_free(w_step1);
    glorp_free(w_step2);
    glorp_free(y_adj);

    return res;
}

LdscBivariateResult run_bivariate_ldsc(
    const LdscPanel *panel,
    const LdscUnivariateResult *r1,
    const LdscUnivariateResult *r2
) {
    double *z1z2 = (double *)glorp_malloc(LDSC_M * sizeof(double));
    double *w_biv = (double *)glorp_malloc(LDSC_M * sizeof(double));
    double n_geom = sqrt(panel->n_gwas1 * panel->n_gwas2);

    for (int j = 0; j < LDSC_M; j++) {
        z1z2[j] = panel->z1[j] * panel->z2[j];
        double l = panel->ld_scores[j];
        double p1 = 1.0 + (panel->n_gwas1 * r1->h2 * l) / (double)LDSC_M;
        double p2 = 1.0 + (panel->n_gwas2 * r2->h2 * l) / (double)LDSC_M;
        w_biv[j] = 1.0 / (l * p1 * p2);
    }

    double blk_xx[LDSC_N_BLOCKS], blk_x1[LDSC_N_BLOCKS], blk_11[LDSC_N_BLOCKS];
    double blk_xy[LDSC_N_BLOCKS], blk_1y[LDSC_N_BLOCKS];
    double tot_xx = 0.0, tot_x1 = 0.0, tot_11 = 0.0, tot_xy = 0.0, tot_1y = 0.0;
    int blk_sz = LDSC_M / LDSC_N_BLOCKS;

    for (int b = 0; b < LDSC_N_BLOCKS; b++) {
        int s = b * blk_sz;
        int e = (b == LDSC_N_BLOCKS - 1) ? LDSC_M : (s + blk_sz);
        accumulate_suff_stats_simd(
            panel->ld_scores, z1z2, w_biv, s, e,
            &blk_xx[b], &blk_x1[b], &blk_11[b], &blk_xy[b], &blk_1y[b]
        );
        tot_xx += blk_xx[b];
        tot_x1 += blk_x1[b];
        tot_11 += blk_11[b];
        tot_xy += blk_xy[b];
        tot_1y += blk_1y[b];
    }

    WlsPair full = solve_wls_2x2(tot_xx, tot_x1, tot_11, tot_xy, tot_1y);
    double gencov = full.slope * ((double)LDSC_M / n_geom);
    double denom_h2 = sqrt(fabs(r1->h2 * r2->h2));
    double rg = (denom_h2 > 1e-9) ? (gencov / denom_h2) : 0.0;

    double j_gc[LDSC_N_BLOCKS], j_int[LDSC_N_BLOCKS];
    double m_gc = 0.0, m_int = 0.0;
    for (int b = 0; b < LDSC_N_BLOCKS; b++) {
        WlsPair loo = solve_wls_2x2(
            tot_xx - blk_xx[b], tot_x1 - blk_x1[b], tot_11 - blk_11[b],
            tot_xy - blk_xy[b], tot_1y - blk_1y[b]
        );
        j_gc[b] = loo.slope * ((double)LDSC_M / n_geom);
        j_int[b] = loo.intercept;
        m_gc += j_gc[b];
        m_int += j_int[b];
    }
    m_gc /= (double)LDSC_N_BLOCKS;
    m_int /= (double)LDSC_N_BLOCKS;

    double var_gc = 0.0, var_int = 0.0;
    for (int b = 0; b < LDSC_N_BLOCKS; b++) {
        double dg = j_gc[b] - m_gc;
        double di = j_int[b] - m_int;
        var_gc += dg * dg;
        var_int += di * di;
    }
    double scale = (double)(LDSC_N_BLOCKS - 1) / (double)LDSC_N_BLOCKS;
    double gencov_se = sqrt(scale * var_gc);
    double int_se = sqrt(scale * var_int);

    LdscBivariateResult out;
    out.gencov = gencov;
    out.gencov_se = gencov_se;
    out.intercept = full.intercept;
    out.intercept_se = int_se;
    out.rg = rg;
    out.rg_se = (denom_h2 > 1e-9) ? (gencov_se / denom_h2) : 0.0;

    glorp_free(z1z2);
    glorp_free(w_biv);
    return out;
}
