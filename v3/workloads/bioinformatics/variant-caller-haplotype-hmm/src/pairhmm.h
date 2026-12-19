#ifndef PAIRHMM_H
#define PAIRHMM_H

#include <stdint.h>
#include <stddef.h>

#define PAIRHMM_MAX_READ_LEN 96
#define PAIRHMM_MAX_HAP_LEN  128
#define PAIRHMM_MAX_READS    32
#define PAIRHMM_MAX_HAPS     16
#define PAIRHMM_MAX_PHRED    64

/* Scale factor 2^40 used for floating-point mantissa guard */
#define PAIRHMM_RESCALE_UP   1099511627776.0f
#define PAIRHMM_RESCALE_DN   9.094947017729282e-13f
#define PAIRHMM_LOW_THRESH   1.0e-18f
#define PAIRHMM_HIGH_THRESH  1.0e+18f
#define PAIRHMM_LOG_SCALE40  27.725887222397812  /* 40 * ln(2) */

typedef struct {
    char bases[PAIRHMM_MAX_READ_LEN];
    uint8_t base_quals[PAIRHMM_MAX_READ_LEN];
    uint8_t ins_quals[PAIRHMM_MAX_READ_LEN];
    uint8_t del_quals[PAIRHMM_MAX_READ_LEN];
    uint8_t gcp_quals[PAIRHMM_MAX_READ_LEN];
    uint16_t len;
} PairHmmRead;

typedef struct {
    char bases[PAIRHMM_MAX_HAP_LEN];
    uint16_t len;
    uint8_t is_alt;
    uint8_t variant_type;
} PairHmmHaplotype;

typedef struct {
    PairHmmRead reads[PAIRHMM_MAX_READS];
    PairHmmHaplotype haps[PAIRHMM_MAX_HAPS];
    uint16_t num_reads;
    uint16_t num_haps;
} ActiveRegion;

typedef struct {
    float qual_to_error[PAIRHMM_MAX_PHRED];
    float qual_to_match[PAIRHMM_MAX_PHRED];
    float match_to_match[PAIRHMM_MAX_PHRED][PAIRHMM_MAX_PHRED];
    float match_to_ins[PAIRHMM_MAX_PHRED];
    float match_to_del[PAIRHMM_MAX_PHRED];
    float indel_to_match[PAIRHMM_MAX_PHRED];
    float indel_to_indel[PAIRHMM_MAX_PHRED];
} PairHmmTables;

typedef struct {
    double gl_00;
    double gl_01;
    double gl_11;
    double qual_phred;
    uint8_t best_gt; /* 0=0/0, 1=0/1, 2=1/1 */
    uint8_t best_alt_hap;
} VariantCall;

/* WAT multivalue + branch-hinted mantissa guard helper */
__attribute__((import_module("hmm"), import_name("hmm_guard_classify")))
int32_t hmm_guard_classify(float min_lane, float max_lane, float low_t, float high_t);

void pairhmm_init_tables(PairHmmTables *tbl);
double pairhmm_forward_scalar(const PairHmmTables *tbl, const PairHmmRead *read, const PairHmmHaplotype *hap);
void pairhmm_forward_4reads_relaxed(const PairHmmTables *tbl, const PairHmmRead *reads4[4],
                                    const PairHmmHaplotype *hap, double out_log_ll[4]);
double pairhmm_logsumexp(const double *vals, size_t n);
void pairhmm_build_region(uint32_t region_idx, ActiveRegion *reg);
VariantCall pairhmm_score_locus(const PairHmmTables *tbl, const ActiveRegion *reg, uint64_t *matrix_hash_out);

#endif
