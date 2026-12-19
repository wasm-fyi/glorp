#ifndef POA_SIMD_ALIGNER_HPP
#define POA_SIMD_ALIGNER_HPP

#include "poa_graph.hpp"
#include <stdint.h>

struct PoaAlignParams {
    int16_t match;     // e.g. +5
    int16_t mismatch;  // e.g. -4
    int16_t gap_open;  // first gap base penalty (e.g. -8)
    int16_t gap_ext;   // subsequent gap base penalty (e.g. -6), requires gap_open <= gap_ext
    int32_t band_half; // half-band width in bases (e.g. 56)
};

struct PoaAlignResult {
    int32_t score;
    int32_t aligned_bases;
    int32_t insertions;
    int32_t deletions;
};

struct PoaAlignWorkspace {
    int16_t *profile;
    size_t profile_cap;

    int16_t *H_slab;
    int16_t *E_slab;
    int16_t *F_slab;
    size_t slab_cap;

    int32_t *node_col_pos;
    int32_t node_cap;

    void init();
    void ensure(int32_t n_nodes, int32_t padded_len, int32_t row_stride);
    void destroy();
};

// Aligns a query sequence to a topologically sorted POA DAG using Wasm SIMD128 (i16x8)
// banded affine-gap DP with 3-step parallel SIMD prefix-max for horizontal E gaps.
// Writes `out_alignment[q] = matched node_id` (or -1 for query insertion).
PoaAlignResult poa_align_simd128(
    const PoaGraph &graph,
    const uint8_t *seq,
    int32_t seq_len,
    const PoaAlignParams &params,
    PoaAlignWorkspace &ws,
    int32_t *out_alignment
);

#endif // POA_SIMD_ALIGNER_HPP
