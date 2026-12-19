#ifndef ZUKER_DP_HPP
#define ZUKER_DP_HPP

#include "turner2004.hpp"
#include <stdint.h>

struct ZukerFoldResult {
    int32_t mfe;              // Minimum Free Energy in dcal/mol (e.g. -3420 = -34.20 kcal/mol)
    int32_t verified_energy;  // Independently recomputed Turner-2004 energy from dot-bracket tree
    int32_t seq_len;
    int32_t num_pairs;
    int32_t num_hairpins;
    int32_t num_stacks;
    int32_t num_bulges;
    int32_t num_internals;
    int32_t num_multiloops;
    int16_t *pair_table;      // pair_table[i] = j if paired, -1 if unpaired
    char *dot_bracket;        // null-terminated dot-bracket secondary structure
};

struct ZukerWorkspace {
    int32_t cap_n;
    int32_t stride;
    int32_t *V;
    int32_t *WM;
    int32_t *WM_T; // Transposed WM[j * stride + k] = WM(k, j) for contiguous SIMD128 scans
    int32_t *WM2;
    int32_t *W;
    int32_t *ext_branch;

    void init();
    void ensure(int32_t n);
    void destroy();
};

ZukerFoldResult zuker_fold_mfe_simd128(
    const TurnerParams &tp,
    const uint8_t *seq,
    int32_t n,
    ZukerWorkspace &ws
);

void zuker_free_result(ZukerFoldResult &res);

#endif // ZUKER_DP_HPP
