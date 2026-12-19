#include "ldsc.h"
#include "lz4.h"
#include <math.h>
#include <stdlib.h>

static double rand_norm(uint64_t *rng) {
    /* Box-Muller transform for deterministic N(0, 1) draws */
    uint64_t u1_bits = glorp_splitmix64(rng) >> 11;
    uint64_t u2_bits = glorp_splitmix64(rng) >> 11;
    double u1 = (double)(u1_bits + 1ULL) * (1.0 / 9007199254740993.0);
    double u2 = (double)u2_bits * (1.0 / 9007199254740992.0);
    return sqrt(-2.0 * log(u1)) * cos(2.0 * M_PI * u2);
}

static double rand_u01(uint64_t *rng) {
    return (double)(glorp_splitmix64(rng) >> 11) * (1.0 / 9007199254740992.0);
}

LdscPanel *build_ldsc_panel(uint64_t *rng) {
    LdscPanel *panel = (LdscPanel *)glorp_calloc(1, sizeof(LdscPanel));
    panel->geno_z    = (float *)glorp_malloc((size_t)LDSC_M * LDSC_N_REF * sizeof(float));
    panel->ld_scores = (double *)glorp_calloc(LDSC_M, sizeof(double));
    panel->z1        = (double *)glorp_malloc(LDSC_M * sizeof(double));
    panel->z2        = (double *)glorp_malloc(LDSC_M * sizeof(double));
    panel->chrom_id  = (uint8_t *)glorp_malloc(LDSC_M * sizeof(uint8_t));
    panel->n_gwas1   = 80000.0;
    panel->n_gwas2   = 65000.0;

    /* Synthesize diploid genotype dosages {0, 1, 2} with haplotype LD blocks */
    const size_t raw_bytes = (size_t)LDSC_M * LDSC_N_REF;
    uint8_t *dosage_raw = (uint8_t *)glorp_malloc(raw_bytes);
    uint8_t *hap_anchor = (uint8_t *)glorp_malloc(LDSC_N_REF * 2);

    for (int chr = 0; chr < LDSC_N_CHROMS; chr++) {
        for (int local = 0; local < LDSC_SNPS_CHR; local++) {
            int j = chr * LDSC_SNPS_CHR + local;
            panel->chrom_id[j] = (uint8_t)chr;

            /* Recombination block boundary every 16 SNPs */
            if ((local % 16) == 0) {
                double p_anc = 0.15 + 0.35 * rand_u01(rng);
                for (int h = 0; h < LDSC_N_REF * 2; h++) {
                    hap_anchor[h] = (rand_u01(rng) < p_anc) ? 1u : 0u;
                }
            } else {
                /* Small mutation/recombination drift within LD block */
                for (int h = 0; h < LDSC_N_REF * 2; h++) {
                    if (rand_u01(rng) < 0.06) {
                        hap_anchor[h] ^= 1u;
                    }
                }
            }

            uint8_t *row = dosage_raw + (size_t)j * LDSC_N_REF;
            for (int ind = 0; ind < LDSC_N_REF; ind++) {
                uint8_t g = (uint8_t)(hap_anchor[2 * ind] + hap_anchor[2 * ind + 1]);
                if (rand_u01(rng) < 0.02) {
                    g = (uint8_t)((g + 1u) % 3u);
                }
                row[ind] = g;
            }
        }
    }

    /* Compress & decompress genotype dosage matrix using vendored LZ4 */
    int max_dst = LZ4_compressBound((int)raw_bytes);
    char *lz4_buf = (char *)glorp_malloc((size_t)max_dst);
    int comp_sz = LZ4_compress_default((const char *)dosage_raw, lz4_buf, (int)raw_bytes, max_dst);
    uint8_t *dosage_dec = (uint8_t *)glorp_malloc(raw_bytes);
    int dec_sz = LZ4_decompress_safe(lz4_buf, (char *)dosage_dec, comp_sz, (int)raw_bytes);
    if (comp_sz <= 0 || dec_sz != (int)raw_bytes) {
        __builtin_trap();
    }
    panel->lz4_bytes = (uint32_t)comp_sz;

    /* Standardize each SNP column to mean 0, unit variance */
    for (int j = 0; j < LDSC_M; j++) {
        const uint8_t *row = dosage_dec + (size_t)j * LDSC_N_REF;
        double sum = 0.0, sum2 = 0.0;
        for (int i = 0; i < LDSC_N_REF; i++) {
            double v = (double)row[i];
            sum += v;
            sum2 += v * v;
        }
        double mean = sum / (double)LDSC_N_REF;
        double var = (sum2 / (double)LDSC_N_REF) - mean * mean;
        double inv_sd = (var > 1e-6) ? (1.0 / sqrt(var)) : 0.0;
        float *zrow = panel->geno_z + (size_t)j * LDSC_N_REF;
        for (int i = 0; i < LDSC_N_REF; i++) {
            zrow[i] = (float)(((double)row[i] - mean) * inv_sd);
        }
    }

    /* Generate true causal SNP effects (bivariate normal with h2_1=0.42, h2_2=0.35, rg=0.60) */
    double *beta1 = (double *)glorp_malloc(LDSC_M * sizeof(double));
    double *beta2 = (double *)glorp_malloc(LDSC_M * sizeof(double));
    double sd1 = sqrt(0.42 / (double)LDSC_M);
    double sd2 = sqrt(0.35 / (double)LDSC_M);
    double rg_true = 0.60;
    double rg_ortho = sqrt(1.0 - rg_true * rg_true);

    for (int j = 0; j < LDSC_M; j++) {
        double e1 = rand_norm(rng);
        double e2 = rand_norm(rng);
        beta1[j] = sd1 * e1;
        beta2[j] = sd2 * (rg_true * e1 + rg_ortho * e2);
    }

    /* Propagate marginal GWAS Z-scores through local LD structure + stratification intercepts */
    double *marg1 = (double *)glorp_calloc(LDSC_M, sizeof(double));
    double *marg2 = (double *)glorp_calloc(LDSC_M, sizeof(double));
    for (int j = 0; j < LDSC_M; j++) {
        int chr = panel->chrom_id[j];
        int lo = j - LDSC_LD_WIN;
        int hi = j + LDSC_LD_WIN;
        if (lo < 0) lo = 0;
        if (hi >= LDSC_M) hi = LDSC_M - 1;
        const float *zj = panel->geno_z + (size_t)j * LDSC_N_REF;
        double m1 = 0.0, m2 = 0.0;
        for (int k = lo; k <= hi; k++) {
            if (panel->chrom_id[k] != chr) continue;
            const float *zk = panel->geno_z + (size_t)k * LDSC_N_REF;
            double dot = 0.0;
            for (int i = 0; i < LDSC_N_REF; i++) {
                dot += (double)zj[i] * (double)zk[i];
            }
            double r_jk = dot / (double)LDSC_N_REF;
            m1 += r_jk * beta1[k];
            m2 += r_jk * beta2[k];
        }
        marg1[j] = m1;
        marg2[j] = m2;
    }

    /* Add correlated environmental/stratification noise (intercepts a1=1.18, a2=1.09, a12=0.14) */
    double sd_env1 = sqrt(1.18);
    double sd_env2 = sqrt(1.09);
    double rho_env = 0.14 / (sd_env1 * sd_env2);
    double rho_env_orth = sqrt(1.0 - rho_env * rho_env);
    double sqrt_n1 = sqrt(panel->n_gwas1);
    double sqrt_n2 = sqrt(panel->n_gwas2);

    for (int j = 0; j < LDSC_M; j++) {
        double n1 = rand_norm(rng);
        double n2 = rand_norm(rng);
        panel->z1[j] = sqrt_n1 * marg1[j] + sd_env1 * n1;
        panel->z2[j] = sqrt_n2 * marg2[j] + sd_env2 * (rho_env * n1 + rho_env_orth * n2);
    }

    glorp_free(dosage_raw);
    glorp_free(hap_anchor);
    glorp_free(lz4_buf);
    glorp_free(dosage_dec);
    glorp_free(beta1);
    glorp_free(beta2);
    glorp_free(marg1);
    glorp_free(marg2);

    return panel;
}
