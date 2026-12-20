#include "query.hpp"
#include "yyjson.h"
#include <string.h>

static double compute_sel_selectivity(const Catalog& cat, const QuerySpec& q, const SelectionPred& sp) {
    const TableMeta& tm = cat.tables[q.rel_table_ids[sp.rel_idx]];
    const Histogram& h = tm.cols[sp.col_idx].hist;
    switch (sp.op) {
        case PredOp::EQ:
            return h.estimate_eq(sp.lo);
        case PredOp::RANGE:
            return h.estimate_range(sp.lo, sp.hi);
        case PredOp::IN_LIST: {
            double p = h.estimate_eq(sp.lo) * static_cast<double>(sp.list_len);
            if (p > 0.95) p = 0.95;
            return p;
        }
    }
    return 0.25;
}

static double compute_join_selectivity(const Catalog& cat, const QuerySpec& q, uint8_t lrel, uint8_t lcol, uint8_t rrel, uint8_t rcol) {
    double ndv_l = cat.tables[q.rel_table_ids[lrel]].cols[lcol].hist.ndv;
    double ndv_r = cat.tables[q.rel_table_ids[rrel]].cols[rcol].hist.ndv;
    double mx = ndv_l > ndv_r ? ndv_l : ndv_r;
    if (mx < 1.0) mx = 1.0;
    return 1.0 / mx;
}

static void add_interesting_order(QuerySpec& q, int8_t rel, int8_t col) {
    OrderKey ok{rel, col};
    for (uint32_t i = 0; i < q.num_interesting_orders; i++) {
        if (q.interesting_orders[i] == ok) return;
    }
    if (q.num_interesting_orders < MAX_ORDER_KEYS) {
        q.interesting_orders[q.num_interesting_orders++] = ok;
    }
}

void QuerySpec::derive_equivalence_classes(const Catalog& cat) {
    // Union-Find over (rel_idx * MAX_COLS_PER_TABLE + col_idx)
    static constexpr uint32_t N = MAX_QUERY_TABLES * MAX_COLS_PER_TABLE;
    uint16_t parent[N];
    for (uint32_t i = 0; i < N; i++) parent[i] = static_cast<uint16_t>(i);

    auto find_root = [&](uint16_t x) -> uint16_t {
        while (parent[x] != x) {
            parent[x] = parent[parent[x]];
            x = parent[x];
        }
        return x;
    };
    auto unite = [&](uint16_t a, uint16_t b) {
        uint16_t ra = find_root(a);
        uint16_t rb = find_root(b);
        if (ra != rb) parent[rb] = ra;
    };

    for (uint32_t j = 0; j < num_joins; j++) {
        uint16_t a = static_cast<uint16_t>(joins[j].left_rel * MAX_COLS_PER_TABLE + joins[j].left_col);
        uint16_t b = static_cast<uint16_t>(joins[j].right_rel * MAX_COLS_PER_TABLE + joins[j].right_col);
        unite(a, b);
    }

    // Propagate equality selections across equivalence classes (predicate pushdown!)
    uint32_t orig_sels = num_selections;
    for (uint32_t s = 0; s < orig_sels; s++) {
        if (selections[s].op != PredOp::EQ) continue;
        uint16_t key = static_cast<uint16_t>(selections[s].rel_idx * MAX_COLS_PER_TABLE + selections[s].col_idx);
        uint16_t root = find_root(key);
        for (uint32_t r = 0; r < num_rels; r++) {
            const TableMeta& tm = cat.tables[rel_table_ids[r]];
            for (uint8_t c = 0; c < tm.num_cols; c++) {
                uint16_t cand = static_cast<uint16_t>(r * MAX_COLS_PER_TABLE + c);
                if (cand != key && find_root(cand) == root) {
                    bool exists = false;
                    for (uint32_t k = 0; k < num_selections; k++) {
                        if (selections[k].rel_idx == r && selections[k].col_idx == c &&
                            selections[k].op == PredOp::EQ && selections[k].lo == selections[s].lo) {
                            exists = true;
                            break;
                        }
                    }
                    if (!exists && num_selections < MAX_SELECTIONS) {
                        SelectionPred& np = selections[num_selections++];
                        np.rel_idx = static_cast<uint8_t>(r);
                        np.col_idx = c;
                        np.op = PredOp::EQ;
                        np.lo = selections[s].lo;
                        np.hi = selections[s].lo;
                        np.list_len = 1;
                        np.inferred = true;
                        np.selectivity = compute_sel_selectivity(cat, *this, np);
                    }
                }
            }
        }
    }

    // Derive transitive join edges inside equivalence classes (enables bushy orders!)
    uint32_t orig_joins = num_joins;
    for (uint32_t i = 0; i < orig_joins; i++) {
        for (uint32_t j = i + 1; j < orig_joins; j++) {
            uint16_t r1a = find_root(static_cast<uint16_t>(joins[i].left_rel * MAX_COLS_PER_TABLE + joins[i].left_col));
            uint16_t r2a = find_root(static_cast<uint16_t>(joins[j].left_rel * MAX_COLS_PER_TABLE + joins[j].left_col));
            if (r1a != r2a) continue;

            uint8_t rels[4] = { joins[i].left_rel, joins[i].right_rel, joins[j].left_rel, joins[j].right_rel };
            uint8_t cols[4] = { joins[i].left_col, joins[i].right_col, joins[j].left_col, joins[j].right_col };
            for (int a = 0; a < 2; a++) {
                for (int b = 2; b < 4; b++) {
                    if (rels[a] == rels[b]) continue;
                    uint8_t lr = rels[a] < rels[b] ? rels[a] : rels[b];
                    uint8_t lc = rels[a] < rels[b] ? cols[a] : cols[b];
                    uint8_t rr = rels[a] < rels[b] ? rels[b] : rels[a];
                    uint8_t rc = rels[a] < rels[b] ? cols[b] : cols[a];
                    bool found = false;
                    for (uint32_t k = 0; k < num_joins; k++) {
                        if ((joins[k].left_rel == lr && joins[k].right_rel == rr) ||
                            (joins[k].left_rel == rr && joins[k].right_rel == lr)) {
                            found = true;
                            break;
                        }
                    }
                    if (!found && num_joins < MAX_JOINS) {
                        JoinPred& nj = joins[num_joins++];
                        nj.left_rel = lr;
                        nj.left_col = lc;
                        nj.right_rel = rr;
                        nj.right_col = rc;
                        nj.inferred = true;
                        nj.selectivity = compute_join_selectivity(cat, *this, lr, lc, rr, rc);
                    }
                }
            }
        }
    }
}

bool QuerySpec::load_from_json(const Catalog& cat, const char* json, size_t len) {
    memset(this, 0, sizeof(QuerySpec));
    required_order = {-1, -1};

    yyjson_doc* doc = yyjson_read(json, len, 0);
    if (!doc) return false;
    yyjson_val* root = yyjson_doc_get_root(doc);

    yyjson_val* jrels = yyjson_obj_get(root, "rels");
    if (!jrels || !yyjson_is_arr(jrels)) {
        yyjson_doc_free(doc);
        return false;
    }

    size_t idx, max;
    yyjson_val* item;
    yyjson_arr_foreach(jrels, idx, max, item) {
        if (num_rels >= MAX_QUERY_TABLES) break;
        int tid = cat.find_table(yyjson_get_str(item));
        if (tid < 0) {
            yyjson_doc_free(doc);
            return false;
        }
        rel_table_ids[num_rels++] = static_cast<uint32_t>(tid);
    }

    yyjson_val* jsels = yyjson_obj_get(root, "sels");
    if (jsels && yyjson_is_arr(jsels)) {
        yyjson_arr_foreach(jsels, idx, max, item) {
            if (num_selections >= MAX_SELECTIONS) break;
            uint8_t r = static_cast<uint8_t>(yyjson_get_uint(yyjson_obj_get(item, "rel")));
            const char* cname = yyjson_get_str(yyjson_obj_get(item, "col"));
            int c = cat.find_col(rel_table_ids[r], cname);
            if (c < 0) continue;

            SelectionPred& sp = selections[num_selections++];
            sp.rel_idx = r;
            sp.col_idx = static_cast<uint8_t>(c);
            const char* op = yyjson_get_str(yyjson_obj_get(item, "op"));
            if (op && strcmp(op, "eq") == 0) {
                sp.op = PredOp::EQ;
                sp.lo = static_cast<int32_t>(yyjson_get_sint(yyjson_obj_get(item, "val")));
                sp.hi = sp.lo;
            } else if (op && strcmp(op, "in") == 0) {
                sp.op = PredOp::IN_LIST;
                sp.lo = static_cast<int32_t>(yyjson_get_sint(yyjson_obj_get(item, "val")));
                sp.hi = sp.lo;
                sp.list_len = static_cast<uint8_t>(yyjson_get_uint(yyjson_obj_get(item, "len")));
            } else {
                sp.op = PredOp::RANGE;
                sp.lo = static_cast<int32_t>(yyjson_get_sint(yyjson_obj_get(item, "lo")));
                sp.hi = static_cast<int32_t>(yyjson_get_sint(yyjson_obj_get(item, "hi")));
            }
            sp.inferred = false;
            sp.selectivity = compute_sel_selectivity(cat, *this, sp);
        }
    }

    yyjson_val* jjoins = yyjson_obj_get(root, "joins");
    if (jjoins && yyjson_is_arr(jjoins)) {
        yyjson_arr_foreach(jjoins, idx, max, item) {
            if (num_joins >= MAX_JOINS) break;
            uint8_t lr = static_cast<uint8_t>(yyjson_get_uint(yyjson_obj_get(item, "lrel")));
            uint8_t rr = static_cast<uint8_t>(yyjson_get_uint(yyjson_obj_get(item, "rrel")));
            int lc = cat.find_col(rel_table_ids[lr], yyjson_get_str(yyjson_obj_get(item, "lcol")));
            int rc = cat.find_col(rel_table_ids[rr], yyjson_get_str(yyjson_obj_get(item, "rcol")));
            if (lc < 0 || rc < 0) continue;

            JoinPred& jp = joins[num_joins++];
            jp.left_rel = lr;
            jp.left_col = static_cast<uint8_t>(lc);
            jp.right_rel = rr;
            jp.right_col = static_cast<uint8_t>(rc);
            jp.inferred = false;
            jp.selectivity = compute_join_selectivity(cat, *this, lr, jp.left_col, rr, jp.right_col);
            add_interesting_order(*this, static_cast<int8_t>(lr), static_cast<int8_t>(lc));
            add_interesting_order(*this, static_cast<int8_t>(rr), static_cast<int8_t>(rc));
        }
    }

    yyjson_val* jord = yyjson_obj_get(root, "order_by");
    if (jord && yyjson_is_obj(jord)) {
        uint8_t r = static_cast<uint8_t>(yyjson_get_uint(yyjson_obj_get(jord, "rel")));
        int c = cat.find_col(rel_table_ids[r], yyjson_get_str(yyjson_obj_get(jord, "col")));
        if (c >= 0) {
            required_order = {static_cast<int8_t>(r), static_cast<int8_t>(c)};
            add_interesting_order(*this, required_order.rel_idx, required_order.col_idx);
        }
    }
    has_group_by = yyjson_get_bool(yyjson_obj_get(root, "group_by"));

    yyjson_doc_free(doc);
    derive_equivalence_classes(cat);
    return num_rels > 0;
}
