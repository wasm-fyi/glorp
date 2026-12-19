#ifndef ZONEMAP_H
#define ZONEMAP_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <string.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"
#include "xxhash.h"

#define NUM_ROW_GROUPS 64u
#define RG_ROWS        256u
#define VALID_WORDS    (RG_ROWS / 64u)
#define RG_BLOOM_WORDS 16u /* 1024-bit per-row-group Bloom filter */

typedef enum {
    COL_TS = 0,
    COL_TENANT = 1,
    COL_AMOUNT = 2
} ColumnId;

typedef enum {
    PRED_AND = 0,
    PRED_OR,
    PRED_NOT,
    PRED_EQ_I64,
    PRED_BETWEEN_I64,
    PRED_EQ_TENANT,
    PRED_IN_TENANT,
    PRED_LT_F64,
    PRED_BETWEEN_F64,
    PRED_IS_NULL,
    PRED_IS_NOT_NULL
} PredOp;

typedef enum {
    ZM_ALL_FALSE = 0,
    ZM_ALL_TRUE  = 1,
    ZM_MAYBE     = 2
} ZoneEvalResult;

typedef struct {
    PredOp op;
    uint8_t left;
    uint8_t right;
    ColumnId col;
    int64_t i_lo;
    int64_t i_hi;
    double f_lo;
    double f_hi;
    int32_t in_vals[4];
    uint32_t in_len;
} PredNode;

typedef struct {
    PredNode nodes[16];
    uint32_t count;
    uint8_t root;
} PredExpr;

typedef struct {
    uint32_t row_count;
    int64_t min_ts;
    int64_t max_ts;
    uint32_t ts_nulls;

    int32_t min_tenant;
    int32_t max_tenant;
    uint32_t tenant_nulls;
    uint64_t tenant_bloom[RG_BLOOM_WORDS];

    double min_amount;
    double max_amount;
    uint32_t amount_nulls;
} RowGroupStats;

typedef struct {
    int64_t  ts[RG_ROWS];
    uint64_t ts_valid[VALID_WORDS];

    int32_t  tenant[RG_ROWS];
    uint64_t tenant_valid[VALID_WORDS];

    double   amount[RG_ROWS];
    uint64_t amount_valid[VALID_WORDS];
} RowGroupData;

typedef struct {
    RowGroupStats stats[NUM_ROW_GROUPS];
    RowGroupData  groups[NUM_ROW_GROUPS];
} ColumnTable;

void build_row_group_stats(ColumnTable *tbl);
ZoneEvalResult eval_zone_map(const RowGroupStats *st, const PredExpr *expr, uint8_t node_idx);
uint32_t scan_row_group(const RowGroupData *rg, const PredExpr *expr, uint64_t *out_agg);

#endif /* ZONEMAP_H */
