#ifndef HUNT_SZYMANSKI_H
#define HUNT_SZYMANSKI_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"
#include "xxhash.h"

typedef struct {
    int32_t lcs_len;
    int32_t total_matches;
    int32_t thresh_updates;
    uint64_t lcs_digest;
    bool valid;
} HSResult;

HSResult solve_hunt_szymanski(
    const uint16_t *seq_a,
    int32_t len_a,
    const uint16_t *seq_b,
    int32_t len_b,
    int32_t alphabet_size,
    uint16_t *out_lcs,
    int32_t out_cap);

int32_t verify_dp_lcs_len(
    const uint16_t *seq_a,
    int32_t len_a,
    const uint16_t *seq_b,
    int32_t len_b);

uint32_t count_eq_mask_relaxed(const uint16_t *a, const uint16_t *b, int32_t n);

#endif
