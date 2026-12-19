#ifndef BITWEAVING_H
#define BITWEAVING_H

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

typedef enum {
    BW_OP_EQ      = 0,
    BW_OP_NE      = 1,
    BW_OP_LT      = 2,
    BW_OP_LE      = 3,
    BW_OP_GT      = 4,
    BW_OP_GE      = 5,
    BW_OP_BETWEEN = 6
} BwPredOp;

typedef struct {
    uint32_t bit_width;       /* k: 7, 10, or 15 */
    uint32_t seg_width;       /* k + 1 */
    uint32_t codes_per_lane;  /* 64 / seg_width */
    uint32_t codes_per_vec;   /* 2 * codes_per_lane */
    uint32_t num_rows;
    uint32_t num_vecs;
    uint64_t guard_mask_lane; /* 1 at bit (seg_width * i + bit_width) */
    v128_t  *vecs;
} BitWeavingHColumn;

void bw_col_init(BitWeavingHColumn *col, uint32_t bit_width, const uint32_t *values, uint32_t num_rows);
uint32_t bw_col_scan(const BitWeavingHColumn *col, BwPredOp op, uint32_t c_lo, uint32_t c_hi, uint32_t *out_mask_words);
uint32_t bw_materialize_rows(const uint32_t *mask_words, uint32_t num_rows, uint32_t *out_rids);

#endif
