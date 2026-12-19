#ifndef LDSC_H
#define LDSC_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include "glorp_shim.h"

#define LDSC_N_CHROMS    8
#define LDSC_SNPS_CHR    160
#define LDSC_M           (LDSC_N_CHROMS * LDSC_SNPS_CHR) /* 1280 SNPs */
#define LDSC_N_REF       128
#define LDSC_LD_WIN      36
#define LDSC_N_BLOCKS    80

typedef struct {
    float   *geno_z;      /* [LDSC_M * LDSC_N_REF] standardized reference genotypes */
    double  *ld_scores;   /* [LDSC_M] unbiased LD score l_j */
    double  *z1;          /* [LDSC_M] trait 1 GWAS Z-scores */
    double  *z2;          /* [LDSC_M] trait 2 GWAS Z-scores */
    uint8_t *chrom_id;    /* [LDSC_M] chromosome index */
    double   n_gwas1;
    double   n_gwas2;
    uint32_t lz4_bytes;
} LdscPanel;

typedef struct {
    double slope;
    double intercept;
} WlsPair;

typedef struct {
    double h2;
    double h2_se;
    double intercept;
    double intercept_se;
    double lambda_gc;
    double mean_chisq;
    double attenuation_ratio;
    double z_h2;
} LdscUnivariateResult;

typedef struct {
    double gencov;
    double gencov_se;
    double intercept;
    double intercept_se;
    double rg;
    double rg_se;
} LdscBivariateResult;

LdscPanel *build_ldsc_panel(uint64_t *rng);
void compute_ld_scores_simd(LdscPanel *panel);
WlsPair solve_wls_2x2(double s_xx, double s_x1, double s_11, double s_xy, double s_1y);
LdscUnivariateResult run_univariate_ldsc(const LdscPanel *panel, const double *z_vec, double n_gwas);
LdscBivariateResult run_bivariate_ldsc(const LdscPanel *panel, const LdscUnivariateResult *r1, const LdscUnivariateResult *r2);

#endif /* LDSC_H */
