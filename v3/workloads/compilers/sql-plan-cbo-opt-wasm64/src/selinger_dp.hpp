#pragma once
#include "catalog.hpp"
#include "query.hpp"
#include <stdint.h>

enum class PhysOp : uint8_t {
    SEQ_SCAN,
    INDEX_SCAN,
    HASH_JOIN,
    SORT_MERGE_JOIN,
    INDEX_NL_JOIN,
    SORT,
    HASH_AGG,
    STREAM_AGG,
};

struct PlanNode {
    PhysOp op;
    uint32_t rel_mask;
    uint32_t sel_mask;
    uint8_t base_rel;
    uint8_t index_id;
    OrderKey order;
    double est_rows;
    double total_cost;
    double startup_cost;
    const PlanNode* left;
    const PlanNode* right;
    uint64_t structural_hash;
};

struct OptStats {
    uint32_t subsets_explored;
    uint32_t plans_considered;
    uint32_t bushy_splits;
    uint32_t plans_pruned;
    uint32_t pushed_preds;
    uint32_t index_scans_chosen;
    uint32_t hash_joins_chosen;
    uint32_t merge_joins_chosen;
    uint32_t inlj_chosen;
    const PlanNode* best_plan;
};

OptStats optimize_query_selinger(const Catalog& cat, const QuerySpec& q);
bool verify_plan_tree(const PlanNode* root, uint32_t full_mask);
uint64_t hash_plan_tree(const PlanNode* root);
