#pragma once
#include "catalog.hpp"
#include <stdint.h>
#include <stddef.h>

static constexpr uint32_t MAX_QUERY_TABLES = 12;
static constexpr uint32_t MAX_SELECTIONS = 32;
static constexpr uint32_t MAX_JOINS = 48;
static constexpr uint32_t MAX_ORDER_KEYS = 4;

enum class PredOp : uint8_t {
    EQ,
    RANGE,
    IN_LIST,
};

struct SelectionPred {
    uint8_t rel_idx;
    uint8_t col_idx;
    PredOp op;
    int32_t lo;
    int32_t hi;
    uint8_t list_len;
    double selectivity;
    bool inferred;
};

struct JoinPred {
    uint8_t left_rel;
    uint8_t left_col;
    uint8_t right_rel;
    uint8_t right_col;
    double selectivity;
    bool inferred;
};

struct OrderKey {
    int8_t rel_idx; // -1 = unordered
    int8_t col_idx;

    bool operator==(const OrderKey& o) const {
        return rel_idx == o.rel_idx && col_idx == o.col_idx;
    }
    bool valid() const { return rel_idx >= 0 && col_idx >= 0; }
};

struct QuerySpec {
    uint32_t num_rels;
    uint32_t rel_table_ids[MAX_QUERY_TABLES];

    uint32_t num_selections;
    SelectionPred selections[MAX_SELECTIONS];

    uint32_t num_joins;
    JoinPred joins[MAX_JOINS];

    uint32_t num_interesting_orders;
    OrderKey interesting_orders[MAX_ORDER_KEYS];
    OrderKey required_order;
    bool has_group_by;

    bool load_from_json(const Catalog& cat, const char* json, size_t len);
    void derive_equivalence_classes(const Catalog& cat);
};
