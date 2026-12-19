#include "ldsc.h"
#include "xxhash.h"
#include <math.h>

static inline int32_t quant_i32(double v, double scale) {
    if (!isfinite(v)) return 0;
    double x = v * scale;
    if (x > 2000000000.0) x = 2000000000.0;
    if (x < -2000000000.0) x = -2000000000.0;
    return (int32_t)x;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t rng = 0x1D5C20269E3779B9ULL;
    LdscPanel *panel = build_ldsc_panel(&rng);
    compute_ld_scores_simd(panel);

    LdscUnivariateResult res1 = run_univariate_ldsc(panel, panel->z1, panel->n_gwas1);
    LdscUnivariateResult res2 = run_univariate_ldsc(panel, panel->z2, panel->n_gwas2);
    LdscBivariateResult biv = run_bivariate_ldsc(panel, &res1, &res2);

    /* Validate heritability & genetic correlation recovered within physically sane bounds */
    if (res1.h2 <= 0.05 || res1.h2 >= 0.95 ||
        res2.h2 <= 0.05 || res2.h2 >= 0.95 ||
        res1.intercept <= 0.8 || res2.intercept <= 0.8 ||
        biv.rg <= 0.1 || biv.rg >= 1.2) {
        __builtin_trap();
    }

    int32_t summary[20];
    summary[0]  = (int32_t)panel->lz4_bytes;
    summary[1]  = quant_i32(res1.h2, 100000.0);
    summary[2]  = quant_i32(res1.h2_se, 100000.0);
    summary[3]  = quant_i32(res1.intercept, 100000.0);
    summary[4]  = quant_i32(res1.intercept_se, 100000.0);
    summary[5]  = quant_i32(res1.lambda_gc, 100000.0);
    summary[6]  = quant_i32(res1.mean_chisq, 100000.0);
    summary[7]  = quant_i32(res1.attenuation_ratio, 100000.0);
    summary[8]  = quant_i32(res1.z_h2, 10000.0);

    summary[9]  = quant_i32(res2.h2, 100000.0);
    summary[10] = quant_i32(res2.h2_se, 100000.0);
    summary[11] = quant_i32(res2.intercept, 100000.0);
    summary[12] = quant_i32(res2.intercept_se, 100000.0);
    summary[13] = quant_i32(res2.lambda_gc, 100000.0);
    summary[14] = quant_i32(res2.mean_chisq, 100000.0);

    summary[15] = quant_i32(biv.gencov, 100000.0);
    summary[16] = quant_i32(biv.gencov_se, 100000.0);
    summary[17] = quant_i32(biv.intercept, 100000.0);
    summary[18] = quant_i32(biv.rg, 100000.0);
    summary[19] = quant_i32(biv.rg_se, 100000.0);

    uint64_t h = XXH64(summary, sizeof(summary), 0x1D5C4242ULL);
    for (int j = 0; j < LDSC_M; j += 8) {
        int32_t ldq = quant_i32(panel->ld_scores[j], 10000.0);
        h = XXH64(&ldq, sizeof(ldq), h);
    }
    return h;
}
