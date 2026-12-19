#ifndef KSW2_TYPES_HPP
#define KSW2_TYPES_HPP

#include <stdint.h>
#include <stddef.h>

// CIGAR operation codes matching SAM/BAM & minimap2 ksw2
static constexpr uint32_t KSW_CIGAR_M = 0; // Match/mismatch
static constexpr uint32_t KSW_CIGAR_I = 1; // Insertion to reference (consumes query)
static constexpr uint32_t KSW_CIGAR_D = 2; // Deletion from reference (consumes target)

static constexpr int32_t KSW_NEG_INF = -0x40000000;

// Alignment configuration flags
static constexpr int32_t KSW_EZ_SCORE_ONLY = 0x01;
static constexpr int32_t KSW_EZ_EXTZ_ONLY  = 0x40;

struct Ksw2Params {
    int8_t match;     // positive match score (e.g. +2)
    int8_t mismatch;  // negative mismatch score (e.g. -4)
    int8_t ambig;     // N-base score (e.g. -1)
    int8_t q;         // short gap open penalty (e.g. 4)
    int8_t e;         // short gap extend penalty (e.g. 2)
    int8_t q2;        // long gap open penalty (e.g. 24)
    int8_t e2;        // long gap extend penalty (e.g. 1)
    int32_t w;        // half-bandwidth (e.g. 96)
    int32_t zdrop;    // Z-drop threshold (e.g. 200 or 400; <0 disables)
    int32_t end_bonus;// bonus for reaching end of query/target
    int32_t flag;
    int8_t mat[25];   // 5x5 DNA scoring matrix (A=0, C=1, G=2, T=3, N=4)
};

struct KswExtzResult {
    int32_t max;        // maximum alignment score
    int32_t max_q;      // query position of max score
    int32_t max_t;      // target position of max score
    int32_t mqe;        // max score when reaching end of query
    int32_t mqe_t;      // target position of mqe
    int32_t mte;        // max score when reaching end of target
    int32_t mte_q;      // query position of mte
    int32_t score;      // score reaching both ends (global) or selected endpoint
    int32_t zdropped;   // 1 if terminated early due to Z-drop
    int32_t reach_end;  // 1 if reached query or target end
    int32_t n_cigar;
    int32_t m_cigar;
    uint32_t *cigar;    // packed (len << 4) | op
};

void ksw2_build_dna_matrix(Ksw2Params &p);

void ksw2_extz2_simd128(
    int32_t qlen, const uint8_t *query,
    int32_t tlen, const uint8_t *target,
    const Ksw2Params &p,
    KswExtzResult *ez
);

// Replays a CIGAR string against (query, target) under the exact dual-affine gap model
// and returns the exact alignment score (for mathematical verification of SIMD DP + traceback).
int32_t ksw2_verify_cigar_score(
    int32_t qlen, const uint8_t *query,
    int32_t tlen, const uint8_t *target,
    const Ksw2Params &p,
    const uint32_t *cigar, int32_t n_cigar,
    int32_t *out_q_consumed, int32_t *out_t_consumed
);

#endif // KSW2_TYPES_HPP
