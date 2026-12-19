#pragma once

#include <stddef.h>
#include <stdint.h>

extern "C" {
#include "glorp_shim.h"
}

namespace promql {

struct StrSpan {
    const char *ptr = nullptr;
    uint32_t len = 0;
};

enum class MatchOp : uint8_t {
    EQ = 0,  // =
    NEQ = 1, // !=
    RE = 2,  // =~
    NRE = 3, // !~
};

struct LabelMatcher {
    MatchOp op;
    StrSpan name;
    StrSpan value;
};

enum class AtModifier : uint8_t {
    NONE = 0,
    TIMESTAMP = 1,
    START = 2,
    END = 3,
};

enum class ExprKind : uint8_t {
    NUMBER = 0,
    STRING = 1,
    VECTOR_SELECTOR = 2,
    MATRIX_SELECTOR = 3,
    SUBQUERY = 4,
    CALL = 5,
    UNARY = 6,
    BINARY = 7,
    AGGREGATION = 8,
    PAREN = 9,
};

enum class BinOp : uint8_t {
    ADD, SUB, MUL, DIV, MOD, POW, ATAN2,
    EQ, NEQ, LTE, LT, GTE, GT,
    AND, OR, UNLESS,
};

enum class AggOp : uint8_t {
    SUM, MIN, MAX, AVG, GROUP, STDDEV, STDVAR,
    COUNT, COUNT_VALUES, BOTTOMK, TOPK, QUANTILE,
    LIMITK, LIMIT_RATIO,
};

enum class Cardinality : uint8_t {
    ONE_TO_ONE = 0,
    MANY_TO_ONE = 1,
    ONE_TO_MANY = 2,
    MANY_TO_MANY = 3,
};

struct Expr;

struct VectorMatch {
    bool has_on = false;
    bool has_ignoring = false;
    bool return_bool = false;
    Cardinality card = Cardinality::ONE_TO_ONE;
    StrSpan *match_labels = nullptr;
    uint32_t match_label_count = 0;
    StrSpan *include_labels = nullptr;
    uint32_t include_label_count = 0;
};

struct Expr {
    ExprKind kind = ExprKind::NUMBER;
    double number_val = 0.0;
    StrSpan str_val{};

    // Selectors / Subqueries
    StrSpan metric_name{};
    LabelMatcher *matchers = nullptr;
    uint32_t matcher_count = 0;
    int64_t range_ms = 0;
    int64_t step_ms = 0;
    int64_t offset_ms = 0;
    AtModifier at_mod = AtModifier::NONE;
    int64_t at_ts_ms = 0;
    Expr *sub_expr = nullptr;

    // Call
    StrSpan func_name{};
    Expr **args = nullptr;
    uint32_t arg_count = 0;

    // Unary / Binary
    bool unary_neg = false;
    BinOp bin_op = BinOp::ADD;
    Expr *lhs = nullptr;
    Expr *rhs = nullptr;
    VectorMatch vmatch{};

    // Aggregation
    AggOp agg_op = AggOp::SUM;
    bool agg_without = false;
    StrSpan *grouping = nullptr;
    uint32_t grouping_count = 0;
    Expr *agg_param = nullptr;
    Expr *agg_expr = nullptr;
};

class AstArena {
public:
    Expr *alloc_expr() {
        Expr *e = static_cast<Expr *>(glorp_calloc(1, sizeof(Expr)));
        return e;
    }

    template <typename T>
    T *alloc_array(uint32_t count) {
        if (count == 0) return nullptr;
        return static_cast<T *>(glorp_calloc(count, sizeof(T)));
    }

    char *copy_str(const char *s, uint32_t len) {
        char *buf = static_cast<char *>(glorp_malloc(len + 1));
        for (uint32_t i = 0; i < len; ++i) buf[i] = s[i];
        buf[len] = '\0';
        return buf;
    }
};

} // namespace promql
