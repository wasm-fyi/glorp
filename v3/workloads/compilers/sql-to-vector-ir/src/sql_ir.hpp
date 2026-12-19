#ifndef SQL_IR_HPP
#define SQL_IR_HPP

#include <stdint.h>
#include <stddef.h>

namespace sqlvec {

static constexpr uint32_t BATCH_SIZE = 256;
static constexpr uint32_t LINEITEM_ROWS = 1024;
static constexpr uint32_t ORDERS_ROWS = 256;
static constexpr uint32_t CUST_ROWS = 64;

enum TableId : uint8_t {
    TBL_LINEITEM = 0,
    TBL_ORDERS   = 1,
    TBL_CUSTOMER = 2,
};

enum ColId : uint8_t {
    COL_ORDERKEY = 0,
    COL_PARTKEY  = 1,
    COL_QTY      = 2,
    COL_PRICE    = 3,
    COL_DISCOUNT = 4,
    COL_CUSTKEY  = 5,
    COL_STATUS   = 6,
    COL_SEGMENT  = 7,
    COL_TAX      = 8,
};

struct alignas(16) ColumnarDB {
    // lineitem (1024 rows)
    int32_t li_orderkey[LINEITEM_ROWS];
    int32_t li_partkey[LINEITEM_ROWS];
    int32_t li_qty[LINEITEM_ROWS];
    float   li_price[LINEITEM_ROWS];
    float   li_discount[LINEITEM_ROWS];
    float   li_tax[LINEITEM_ROWS];
    int32_t li_flag[LINEITEM_ROWS];

    // orders (256 rows)
    int32_t ord_orderkey[ORDERS_ROWS];
    int32_t ord_custkey[ORDERS_ROWS];
    int32_t ord_status[ORDERS_ROWS];
    float   ord_total[ORDERS_ROWS];

    // customer (64 rows)
    int32_t cust_custkey[CUST_ROWS];
    int32_t cust_segment[CUST_ROWS];
    int32_t cust_tier[CUST_ROWS];
};

enum FilterOp : uint8_t {
    F_GT = 0,
    F_LT = 1,
    F_EQ = 2,
    F_GE = 3,
};

struct PredExpr {
    TableId tbl;
    ColId col;
    FilterOp op;
    int32_t imm_i32;
    float imm_f32;
    bool is_float;
};

enum AggKind : uint8_t {
    AGG_SUM_FMA = 0,   // sum(price * discount + tax) via relaxed_madd
    AGG_COUNT   = 1,
    AGG_SUM_I32 = 2,
    AGG_MAX_I32 = 3,
};

struct ParsedQuery {
    TableId base_tbl;
    bool has_join;
    TableId build_tbl;
    ColId join_probe_col;
    ColId join_build_col;
    PredExpr preds[6];
    uint32_t pred_count;
    bool has_group_by;
    ColId group_col;
    AggKind agg_kind;
    bool has_case_select;
    int32_t case_thresh;
    bool has_dot_score;
};

enum VecOp : uint8_t {
    OP_SCAN_BATCH = 0,
    OP_FILTER_I32 = 1,
    OP_FILTER_F32 = 2,
    OP_HASH_BUILD = 3,
    OP_HASH_PROBE = 4,
    OP_EVAL_REVENUE_FMA = 5,   // f32x4.relaxed_madd
    OP_EVAL_CASE_SELECT = 6,   // i32x4.relaxed_laneselect
    OP_EVAL_TRUNC_QUANT = 7,   // i32x4.relaxed_trunc_f32x4_s
    OP_EVAL_DOT_SCORE   = 8,   // i32x4.relaxed_dot_i8x16_i7x16_add
    OP_HASH_AGG         = 9,
    OP_END              = 10,
};

struct VecInsn {
    VecOp op;
    uint8_t tbl;
    uint8_t col;
    uint8_t aux;
    int32_t imm_i;
    float imm_f;
};

struct PipelineStage {
    TableId scan_tbl;
    VecInsn insns[16];
    uint32_t insn_count;
};

struct CompiledPlan {
    PipelineStage stages[3];
    uint32_t stage_count;
    uint32_t pushed_predicates;
    uint32_t fma_ops_emitted;
};

bool parse_sql_query(const char *sql, ParsedQuery &out);
void compile_to_vector_dag(const ParsedQuery &q, CompiledPlan &plan);
uint64_t execute_compiled_plan(const CompiledPlan &plan, const ColumnarDB &db);

} // namespace sqlvec

#endif
