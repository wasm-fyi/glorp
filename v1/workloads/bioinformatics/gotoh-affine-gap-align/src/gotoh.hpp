#ifndef GOTOH_HPP
#define GOTOH_HPP

#include <stddef.h>
#include <stdint.h>

namespace gotoh {

enum class AlignMode : uint8_t {
    Global = 0,
    SemiGlobalFit = 1, // Fit shorter viral read/amplicon A inside reference genome B
};

struct ScoringParams {
    int32_t match;
    int32_t transition;    // A<->G, C<->T
    int32_t transversion;  // purine <-> pyrimidine
    int32_t gap_open;      // positive penalty
    int32_t gap_extend;    // positive penalty
};

struct CigarOp {
    uint16_t len;
    char op;      // '=', 'X', 'I', 'D'
    uint8_t pad;  // explicit zero padding for deterministic hashing
};

struct AlignResult {
    int32_t score;
    int32_t rescore;
    uint32_t matches;
    uint32_t mismatches;
    uint32_t gap_opens;
    uint32_t gap_exts;
    uint32_t cigar_count;
    uint32_t ref_start;
    uint32_t ref_end;
    bool valid_reconstruction;
    CigarOp *cigar;
};

AlignResult align_gotoh(
    const char *seq_a, size_t len_a,
    const char *seq_b, size_t len_b,
    const ScoringParams &params,
    AlignMode mode);

} // namespace gotoh

#endif // GOTOH_HPP
