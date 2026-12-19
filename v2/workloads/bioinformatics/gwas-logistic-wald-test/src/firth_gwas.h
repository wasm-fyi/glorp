#ifndef FIRTH_GWAS_H
#define FIRTH_GWAS_H

#include <stdint.h>

#define GWAS_N 512
#define GWAS_P 5
#define GWAS_M 192

typedef struct {
    double cov[GWAS_P - 1][GWAS_N]; // 4 covariates: intercept, age, sex, PC1
    double y[GWAS_N];              // binary phenotype 0.0 or 1.0
    double genotypes[GWAS_M][GWAS_N]; // imputed dosage [0.0, 2.0]
} GwasCohort;

typedef struct {
    double beta;
    double se;
    double wald_chi2;
    double neg_log10_p;
    int32_t iters;
    int32_t converged;
} SnpWaldResult;

typedef struct {
    double lambda_gc;
    uint32_t significant_hits; // p < 5e-4 (neg_log10_p > 3.301)
    uint32_t manhattan_bins[8];
} GwasSummary;

GwasCohort* generate_gwas_cohort(uint64_t seed);
SnpWaldResult fit_firth_logistic_snp(const GwasCohort* cohort, int snp_idx);
GwasSummary run_gwas_scan(const GwasCohort* cohort, SnpWaldResult* out_results);

#endif // FIRTH_GWAS_H
