#pragma once
#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include "glorp_shim.h"

namespace colvm {

static constexpr uint32_t VECTOR_SIZE = 1024;
static constexpr uint32_t MAX_COLS    = 8;

enum class DType : uint8_t {
    INT32   = 0,
    INT64   = 1,
    FLOAT32 = 2,
};

enum class VectorKind : uint8_t {
    FLAT       = 0,
    CONSTANT   = 1,
    DICTIONARY = 2,
};

struct SelectionVector {
    uint16_t idx[VECTOR_SIZE];
    uint16_t count;

    void set_identity(uint16_t n) {
        count = n;
        for (uint16_t i = 0; i < n; ++i) idx[i] = i;
    }
};

struct ColumnVector {
    DType dtype;
    VectorKind kind;
    alignas(16) int32_t  i32[VECTOR_SIZE];
    alignas(16) float    f32[VECTOR_SIZE];
    uint64_t validity[VECTOR_SIZE / 64]; // 16 words

    void init(DType dt) {
        dtype = dt;
        kind = VectorKind::FLAT;
        memset(validity, 0xFF, sizeof(validity));
    }

    inline bool is_valid(uint16_t row) const {
        return ((validity[row >> 6] >> (row & 63)) & 1ULL) != 0ULL;
    }

    inline void set_null(uint16_t row) {
        validity[row >> 6] &= ~(1ULL << (row & 63));
    }
};

struct DataChunk {
    ColumnVector cols[MAX_COLS];
    uint32_t num_cols;
    uint16_t count;
    SelectionVector sel;
    bool has_sel;

    void reset(uint32_t ncols) {
        num_cols = ncols;
        count = 0;
        has_sel = false;
        sel.count = 0;
    }
};

struct ColumnTable {
    uint32_t num_rows;
    uint32_t num_cols;
    DType col_types[MAX_COLS];
    int32_t* col_i32[MAX_COLS];
    float*   col_f32[MAX_COLS];

    void alloc(uint32_t rows, uint32_t cols, const DType* types);
    void read_chunk(uint32_t row_offset, DataChunk& out) const;
};

// Vectorized SIMD128 predicate & projection operations
enum class CmpOp : uint8_t {
    EQ      = 0,
    GT      = 1,
    GE      = 2,
    LT      = 3,
    LE      = 4,
    BETWEEN = 5,
};

void filter_i32_simd(
    const ColumnVector& vec, CmpOp op, int32_t arg0, int32_t arg1,
    SelectionVector& sel, bool use_existing_sel
);
void filter_f32_simd(
    const ColumnVector& vec, CmpOp op, float arg0, float arg1,
    SelectionVector& sel, bool use_existing_sel
);
void project_disc_revenue_simd(
    const ColumnVector& price, const ColumnVector& disc, const ColumnVector& tax,
    ColumnVector& out_disc_price, ColumnVector& out_charge,
    const SelectionVector* sel, uint16_t count
);
void project_linear_i32_simd(
    const ColumnVector& a, const ColumnVector& b, int32_t mul_a, int32_t mul_b, int32_t bias,
    ColumnVector& out, uint16_t count
);
void flatten_chunk(DataChunk& chunk);
void hash_i32_simd(const int32_t* keys, uint32_t* out_hashes, uint16_t count);

struct GlobalAggResult {
    int64_t sum_qty;
    double  sum_base_price;
    double  sum_disc_price;
    double  sum_charge;
    int32_t min_qty;
    int32_t max_qty;
    uint64_t count;
};

void agg_global_chunk_simd(
    const DataChunk& chunk, uint32_t qty_col, uint32_t price_col,
    uint32_t dprice_col, uint32_t charge_col, GlobalAggResult& acc
);

// Swiss-style SIMD128 Hash Join Table
struct HashJoinTable {
    uint32_t cap;
    uint8_t*  ctrl;       // 0x80 = empty, else H2 7-bit tag
    int32_t*  keys;
    uint32_t* row_ids;
    int32_t*  next_row;   // duplicate chain per build row (-1 end)
    const ColumnTable* build_tbl;
    uint32_t  key_col;
    uint32_t  payload_col0;
    uint32_t  payload_col1;

    void build(const ColumnTable& tbl, uint32_t kcol, uint32_t pcol0, uint32_t pcol1);
    uint16_t probe_chunk(
        const ColumnVector& probe_keys, const SelectionVector* in_sel, uint16_t in_count,
        uint16_t* out_probe_idx, uint32_t* out_build_row, uint32_t& cursor_pos, uint32_t& cursor_chain
    ) const;
};

// Vectorized Grouped Hash Aggregation
struct AggGroup {
    int32_t key0;
    int32_t key1;
    int64_t sum_qty;
    double  sum_disc_price;
    double  sum_charge;
    int32_t min_qty;
    int32_t max_qty;
    uint64_t count;
};

struct HashAggTable {
    uint32_t cap;
    uint8_t*  ctrl;
    uint32_t* group_slot; // index into groups[]
    AggGroup* groups;
    uint32_t  num_groups;

    void init(uint32_t capacity, uint32_t max_groups);
    void aggregate_chunk(
        const ColumnVector& k0, const ColumnVector& k1,
        const ColumnVector& qty, const ColumnVector& dprice, const ColumnVector& charge,
        const SelectionVector* sel, uint16_t count
    );
};

// Query VM Pipeline Driver
struct Database {
    ColumnTable orders;
    ColumnTable lineitem;
    ColumnTable customer;
    void init_tpch_like();
};

uint64_t execute_sql_plans(const Database& db);

} // namespace colvm
