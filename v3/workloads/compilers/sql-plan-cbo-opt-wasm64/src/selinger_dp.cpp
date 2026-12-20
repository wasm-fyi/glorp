#include "selinger_dp.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <string.h>

static constexpr double CPU_TUPLE_COST = 0.01;
static constexpr double CPU_HASH_COST  = 0.015;
static constexpr double IO_SEQ_PAGE    = 1.0;
static constexpr double IO_RAND_PAGE   = 3.5;
static constexpr double HASH_MEM_LIMIT = 50000.0;

static constexpr uint32_t ORDER_SLOTS = MAX_ORDER_KEYS + 1; // slot 0 = unordered

struct DpBucket {
    const PlanNode* plans[ORDER_SLOTS];
};

static double fast_log2(double x) {
    if (x <= 1.0) return 0.0;
    return log(x) / 0.6931471805599453;
}

static uint64_t compute_node_hash(const PlanNode* n) {
    uint64_t buf[6];
    buf[0] = static_cast<uint64_t>(n->op) | (static_cast<uint64_t>(n->base_rel) << 8) | (static_cast<uint64_t>(n->index_id) << 16);
    buf[1] = (static_cast<uint64_t>(n->rel_mask) << 32) | static_cast<uint64_t>(n->sel_mask);
    buf[2] = static_cast<uint64_t>(static_cast<uint8_t>(n->order.rel_idx)) | (static_cast<uint64_t>(static_cast<uint8_t>(n->order.col_idx)) << 8);
    buf[3] = static_cast<uint64_t>(n->est_rows * 100.0);
    buf[4] = n->left ? n->left->structural_hash : 0ULL;
    buf[5] = n->right ? n->right->structural_hash : 0ULL;
    return XXH64(buf, sizeof(buf), 0x9E3779B97F4A7C15ULL);
}

static PlanNode* alloc_node(const PlanNode& tmpl) {
    PlanNode* n = static_cast<PlanNode*>(glorp_malloc(sizeof(PlanNode)));
    // Uses bulk-memory memcpy
    memcpy(n, &tmpl, sizeof(PlanNode));
    n->structural_hash = compute_node_hash(n);
    return n;
}

static double sort_cost(double rows) {
    if (rows <= 1.0) return 0.0;
    return rows * fast_log2(rows) * (CPU_TUPLE_COST * 2.2) + (rows / 100.0) * 0.4;
}

static uint32_t find_order_slot(const QuerySpec& q, const OrderKey& ok) {
    if (!ok.valid()) return 0;
    for (uint32_t i = 0; i < q.num_interesting_orders; i++) {
        if (q.interesting_orders[i] == ok) return i + 1;
    }
    return 0;
}

static void insert_dp_plan(const QuerySpec& q, DpBucket& bucket, const PlanNode* cand, OptStats& stats) {
    uint32_t slot = find_order_slot(q, cand->order);
    const PlanNode* cur = bucket.plans[slot];
    if (!cur || cand->total_cost < cur->total_cost) {
        if (cur) stats.plans_pruned++;
        bucket.plans[slot] = cand;
    } else {
        stats.plans_pruned++;
    }
    // Any sorted plan also satisfies unordered slot 0 if cheaper
    if (slot != 0) {
        const PlanNode* u = bucket.plans[0];
        if (!u || cand->total_cost < u->total_cost) {
            bucket.plans[0] = cand;
        }
    }
}

// Function-pointer join cost evaluators (exercises Wasm2 reference-types call_indirect)
typedef const PlanNode* (*JoinBuilderFn)(
    const Catalog& cat, const QuerySpec& q,
    const PlanNode* left, const PlanNode* right,
    uint32_t combined_mask, double join_sel,
    const JoinPred* matching_joins, uint32_t num_match,
    OptStats& stats
);

static const PlanNode* build_hash_join(
    const Catalog&, const QuerySpec&,
    const PlanNode* left, const PlanNode* right,
    uint32_t combined_mask, double join_sel,
    const JoinPred*, uint32_t,
    OptStats& stats
) {
    stats.plans_considered++;
    const PlanNode* build = left->est_rows <= right->est_rows ? left : right;
    const PlanNode* probe = left->est_rows <= right->est_rows ? right : left;

    double out_rows = build->est_rows * probe->est_rows * join_sel;
    if (out_rows < 1.0) out_rows = 1.0;

    double build_cost = build->est_rows * (CPU_HASH_COST + CPU_TUPLE_COST);
    double spill_cost = build->est_rows > HASH_MEM_LIMIT ? ((build->est_rows - HASH_MEM_LIMIT) / 80.0) * IO_SEQ_PAGE : 0.0;
    double probe_cost = probe->est_rows * CPU_HASH_COST + out_rows * CPU_TUPLE_COST;
    double startup = build->total_cost + build_cost + spill_cost + probe->startup_cost;
    double total = startup + (probe->total_cost - probe->startup_cost) + probe_cost;

    PlanNode tmpl{};
    tmpl.op = PhysOp::HASH_JOIN;
    tmpl.rel_mask = combined_mask;
    tmpl.sel_mask = left->sel_mask | right->sel_mask;
    tmpl.order = {-1, -1};
    tmpl.est_rows = out_rows;
    tmpl.startup_cost = startup;
    tmpl.total_cost = total;
    tmpl.left = build;
    tmpl.right = probe;
    return alloc_node(tmpl);
}

static const PlanNode* build_sort_merge_join(
    const Catalog&, const QuerySpec&,
    const PlanNode* left, const PlanNode* right,
    uint32_t combined_mask, double join_sel,
    const JoinPred* matching_joins, uint32_t num_match,
    OptStats& stats
) {
    if (num_match == 0) return nullptr;
    const PlanNode* best = nullptr;

    for (uint32_t m = 0; m < num_match; m++) {
        stats.plans_considered++;
        const JoinPred& jp = matching_joins[m];
        OrderKey lkey{static_cast<int8_t>(jp.left_rel), static_cast<int8_t>(jp.left_col)};
        OrderKey rkey{static_cast<int8_t>(jp.right_rel), static_cast<int8_t>(jp.right_col)};
        if ((left->rel_mask & (1u << jp.left_rel)) == 0) {
            OrderKey tmp = lkey;
            lkey = rkey;
            rkey = tmp;
        }

        const PlanNode* lnode = left;
        const PlanNode* rnode = right;
        double l_extra = 0.0;
        double r_extra = 0.0;
        if (!(left->order == lkey)) {
            l_extra = sort_cost(left->est_rows);
            PlanNode s{};
            s.op = PhysOp::SORT;
            s.rel_mask = left->rel_mask;
            s.sel_mask = left->sel_mask;
            s.order = lkey;
            s.est_rows = left->est_rows;
            s.startup_cost = left->total_cost + l_extra;
            s.total_cost = left->total_cost + l_extra;
            s.left = left;
            lnode = alloc_node(s);
        }
        if (!(right->order == rkey)) {
            r_extra = sort_cost(right->est_rows);
            PlanNode s{};
            s.op = PhysOp::SORT;
            s.rel_mask = right->rel_mask;
            s.sel_mask = right->sel_mask;
            s.order = rkey;
            s.est_rows = right->est_rows;
            s.startup_cost = right->total_cost + r_extra;
            s.total_cost = right->total_cost + r_extra;
            s.left = right;
            rnode = alloc_node(s);
        }

        double out_rows = left->est_rows * right->est_rows * join_sel;
        if (out_rows < 1.0) out_rows = 1.0;

        double merge_cost = (left->est_rows + right->est_rows + out_rows) * CPU_TUPLE_COST;
        double total = lnode->total_cost + rnode->total_cost + merge_cost;
        if (!best || total < best->total_cost) {
            PlanNode tmpl{};
            tmpl.op = PhysOp::SORT_MERGE_JOIN;
            tmpl.rel_mask = combined_mask;
            tmpl.sel_mask = left->sel_mask | right->sel_mask;
            tmpl.order = lkey;
            tmpl.est_rows = out_rows;
            tmpl.startup_cost = lnode->startup_cost + rnode->startup_cost;
            tmpl.total_cost = total;
            tmpl.left = lnode;
            tmpl.right = rnode;
            best = alloc_node(tmpl);
        }
    }
    return best;
}

static const PlanNode* build_index_nlj(
    const Catalog& cat, const QuerySpec& q,
    const PlanNode* left, const PlanNode* right,
    uint32_t combined_mask, double join_sel,
    const JoinPred* matching_joins, uint32_t num_match,
    OptStats& stats
) {
    // Only applicable if right side is a single base relation with an index on the join key
    if ((right->rel_mask & (right->rel_mask - 1u)) != 0) return nullptr;
    if (left->est_rows > 15000.0) return nullptr;

    uint8_t inner_rel = right->base_rel;
    const TableMeta& tm = cat.tables[q.rel_table_ids[inner_rel]];
    const PlanNode* best = nullptr;

    for (uint32_t m = 0; m < num_match; m++) {
        const JoinPred& jp = matching_joins[m];
        uint8_t inner_col = (jp.left_rel == inner_rel) ? jp.left_col : jp.right_col;
        for (uint8_t idx = 0; idx < tm.num_indexes; idx++) {
            if (tm.indexes[idx].col_idx != inner_col) continue;
            stats.plans_considered++;
            double out_rows = left->est_rows * right->est_rows * join_sel;
            if (out_rows < 1.0) out_rows = 1.0;

            double per_probe_io = static_cast<double>(tm.indexes[idx].tree_height) * 0.5 +
                                  (tm.indexes[idx].clustered ? IO_SEQ_PAGE : IO_RAND_PAGE);
            double probe_cost = left->est_rows * per_probe_io + out_rows * CPU_TUPLE_COST;
            double total = left->total_cost + probe_cost;

            if (!best || total < best->total_cost) {
                PlanNode tmpl{};
                tmpl.op = PhysOp::INDEX_NL_JOIN;
                tmpl.rel_mask = combined_mask;
                tmpl.sel_mask = left->sel_mask | right->sel_mask;
                tmpl.order = left->order; // preserves outer order!
                tmpl.est_rows = out_rows;
                tmpl.startup_cost = left->startup_cost;
                tmpl.total_cost = total;
                tmpl.left = left;
                tmpl.right = right;
                best = alloc_node(tmpl);
            }
        }
    }
    return best;
}

static JoinBuilderFn g_join_builders[3] = {
    build_hash_join,
    build_sort_merge_join,
    build_index_nlj,
};

static uint32_t popcount32(uint32_t x) {
    return static_cast<uint32_t>(__builtin_popcount(x));
}

OptStats optimize_query_selinger(const Catalog& cat, const QuerySpec& q) {
    OptStats stats{};
    const uint32_t n = q.num_rels;
    const uint32_t num_subsets = 1u << n;

    DpBucket* dp = static_cast<DpBucket*>(glorp_malloc(sizeof(DpBucket) * num_subsets));
    memset(dp, 0, sizeof(DpBucket) * num_subsets);

    // 1. Base-relation access path enumeration with predicate pushdown
    for (uint32_t r = 0; r < n; r++) {
        uint32_t mask = 1u << r;
        stats.subsets_explored++;
        const TableMeta& tm = cat.tables[q.rel_table_ids[r]];

        double combined_sel = 1.0;
        uint32_t sel_mask = 0;
        uint32_t col_sel_mask = 0;
        double col_sel[MAX_COLS_PER_TABLE];
        for (uint32_t c = 0; c < MAX_COLS_PER_TABLE; c++) col_sel[c] = 1.0;

        for (uint32_t s = 0; s < q.num_selections; s++) {
            if (q.selections[s].rel_idx == r) {
                sel_mask |= (1u << s);
                double sv = q.selections[s].selectivity;
                combined_sel *= sv;
                col_sel[q.selections[s].col_idx] *= sv;
                col_sel_mask |= (1u << q.selections[s].col_idx);
                stats.pushed_preds++;
            }
        }
        double est_rows = tm.row_count * combined_sel;
        if (est_rows < 1.0) est_rows = 1.0;

        // SeqScan candidate
        {
            stats.plans_considered++;
            PlanNode seq{};
            seq.op = PhysOp::SEQ_SCAN;
            seq.rel_mask = mask;
            seq.sel_mask = sel_mask;
            seq.base_rel = static_cast<uint8_t>(r);
            seq.order = {-1, -1};
            seq.est_rows = est_rows;
            seq.startup_cost = 0.0;
            seq.total_cost = tm.page_count * IO_SEQ_PAGE + tm.row_count * CPU_TUPLE_COST;
            insert_dp_plan(q, dp[mask], alloc_node(seq), stats);
        }

        // IndexScan candidates for every index on this base table
        for (uint8_t idx = 0; idx < tm.num_indexes; idx++) {
            const IndexMeta& im = tm.indexes[idx];
            double isel = (col_sel_mask & (1u << im.col_idx)) ? col_sel[im.col_idx] : 1.0;
            if (isel > 0.45 && find_order_slot(q, {static_cast<int8_t>(r), static_cast<int8_t>(im.col_idx)}) == 0) {
                continue;
            }
            stats.plans_considered++;
            double idx_pages = tm.page_count * 0.25 * isel + static_cast<double>(im.tree_height);
            double heap_io = im.clustered
                ? (tm.page_count * isel * IO_SEQ_PAGE)
                : (tm.row_count * isel * IO_RAND_PAGE * 0.65);
            double cpu = (tm.row_count * isel) * (CPU_TUPLE_COST * 1.3);

            PlanNode iscan{};
            iscan.op = PhysOp::INDEX_SCAN;
            iscan.rel_mask = mask;
            iscan.sel_mask = sel_mask;
            iscan.base_rel = static_cast<uint8_t>(r);
            iscan.index_id = idx;
            iscan.order = {static_cast<int8_t>(r), static_cast<int8_t>(im.col_idx)};
            iscan.est_rows = est_rows;
            iscan.startup_cost = static_cast<double>(im.tree_height) * IO_RAND_PAGE;
            iscan.total_cost = iscan.startup_cost + idx_pages * IO_RAND_PAGE + heap_io + cpu;
            insert_dp_plan(q, dp[mask], alloc_node(iscan), stats);
        }
    }

    // 2. Bottom-up Selinger DP across subset sizes k = 2 .. N (enumerating bushy & left-deep splits!)
    for (uint32_t k = 2; k <= n; k++) {
        for (uint32_t S = 1; S < num_subsets; S++) {
            if (popcount32(S) != k) continue;
            stats.subsets_explored++;

            // Enumerate all non-empty proper submasks s1 of S
            for (uint32_t s1 = (S - 1u) & S; s1 != 0; s1 = (s1 - 1u) & S) {
                uint32_t s2 = S ^ s1;
                if (s1 > s2) continue; // handle asymmetric directions inside loop

                if (!dp[s1].plans[0] || !dp[s2].plans[0]) continue;

                // Collect join predicates connecting s1 and s2
                JoinPred matching[MAX_JOINS];
                uint32_t num_match = 0;
                double join_sel = 1.0;
                for (uint32_t j = 0; j < q.num_joins; j++) {
                    const JoinPred& jp = q.joins[j];
                    bool l_in_1 = (s1 & (1u << jp.left_rel)) != 0;
                    bool r_in_2 = (s2 & (1u << jp.right_rel)) != 0;
                    bool l_in_2 = (s2 & (1u << jp.left_rel)) != 0;
                    bool r_in_1 = (s1 & (1u << jp.right_rel)) != 0;
                    if ((l_in_1 && r_in_2) || (l_in_2 && r_in_1)) {
                        if (num_match < MAX_JOINS) matching[num_match++] = jp;
                        join_sel *= jp.selectivity;
                    }
                }
                // Prune disconnected Cartesian splits unless query is disconnected
                if (num_match == 0) continue;

                if (popcount32(s1) >= 2 && popcount32(s2) >= 2) {
                    stats.bushy_splits++;
                }

                for (uint32_t o1 = 0; o1 < ORDER_SLOTS; o1++) {
                    const PlanNode* p1 = dp[s1].plans[o1];
                    if (!p1) continue;
                    for (uint32_t o2 = 0; o2 < ORDER_SLOTS; o2++) {
                        const PlanNode* p2 = dp[s2].plans[o2];
                        if (!p2) continue;

                        for (uint32_t b = 0; b < 3; b++) {
                            const PlanNode* res = g_join_builders[b](cat, q, p1, p2, S, join_sel, matching, num_match, stats);
                            if (res) insert_dp_plan(q, dp[S], res, stats);
                            if (b == 2) {
                                // Also try reversed outer/inner for INLJ
                                const PlanNode* rev = g_join_builders[2](cat, q, p2, p1, S, join_sel, matching, num_match, stats);
                                if (rev) insert_dp_plan(q, dp[S], rev, stats);
                            }
                        }
                    }
                }
            }
        }
    }

    uint32_t full_mask = num_subsets - 1u;
    const PlanNode* best = dp[full_mask].plans[0];

    // Enforce top-level GROUP BY / ORDER BY if present
    if (best) {
        if (q.has_group_by) {
            const PlanNode* hash_base = best;
            PlanNode hagg{};
            hagg.op = PhysOp::HASH_AGG;
            hagg.rel_mask = full_mask;
            hagg.sel_mask = hash_base->sel_mask;
            hagg.order = {-1, -1};
            hagg.est_rows = hash_base->est_rows * 0.25 > 1.0 ? hash_base->est_rows * 0.25 : 1.0;
            hagg.startup_cost = hash_base->total_cost + hash_base->est_rows * CPU_HASH_COST;
            hagg.total_cost = hagg.startup_cost + hagg.est_rows * CPU_TUPLE_COST;
            hagg.left = hash_base;
            best = alloc_node(hagg);

            if (q.required_order.valid()) {
                uint32_t slot = find_order_slot(q, q.required_order);
                const PlanNode* sorted_plan = dp[full_mask].plans[slot];
                if (sorted_plan) {
                    PlanNode sagg{};
                    sagg.op = PhysOp::STREAM_AGG;
                    sagg.rel_mask = full_mask;
                    sagg.sel_mask = sorted_plan->sel_mask;
                    sagg.order = q.required_order;
                    sagg.est_rows = sorted_plan->est_rows * 0.25 > 1.0 ? sorted_plan->est_rows * 0.25 : 1.0;
                    sagg.startup_cost = sorted_plan->startup_cost;
                    sagg.total_cost = sorted_plan->total_cost + sorted_plan->est_rows * CPU_TUPLE_COST;
                    sagg.left = sorted_plan;
                    if (sagg.total_cost < best->total_cost + sort_cost(best->est_rows)) {
                        best = alloc_node(sagg);
                    }
                }
            }
        }
        if (q.required_order.valid() && !(best->order == q.required_order)) {
            uint32_t slot = find_order_slot(q, q.required_order);
            const PlanNode* already_sorted = !q.has_group_by ? dp[full_mask].plans[slot] : nullptr;
            double sort_added = best->total_cost + sort_cost(best->est_rows);
            if (already_sorted && already_sorted->total_cost <= sort_added) {
                best = already_sorted;
            } else {
                PlanNode srt{};
                srt.op = PhysOp::SORT;
                srt.rel_mask = full_mask;
                srt.sel_mask = best->sel_mask;
                srt.order = q.required_order;
                srt.est_rows = best->est_rows;
                srt.startup_cost = sort_added;
                srt.total_cost = sort_added;
                srt.left = best;
                best = alloc_node(srt);
            }
        }
    }

    // Tally chosen operators in winning physical plan tree
    auto tally = [&](auto& self, const PlanNode* node) -> void {
        if (!node) return;
        switch (node->op) {
            case PhysOp::INDEX_SCAN: stats.index_scans_chosen++; break;
            case PhysOp::HASH_JOIN: stats.hash_joins_chosen++; break;
            case PhysOp::SORT_MERGE_JOIN: stats.merge_joins_chosen++; break;
            case PhysOp::INDEX_NL_JOIN: stats.inlj_chosen++; break;
            default: break;
        }
        self(self, node->left);
        self(self, node->right);
    };
    tally(tally, best);
    stats.best_plan = best;
    return stats;
}

bool verify_plan_tree(const PlanNode* root, uint32_t full_mask) {
    if (!root) return false;
    if (root->rel_mask != full_mask) return false;
    if (root->est_rows <= 0.0 || root->total_cost <= 0.0) return false;
    return true;
}

uint64_t hash_plan_tree(const PlanNode* root) {
    if (!root) return 0;
    return root->structural_hash;
}
