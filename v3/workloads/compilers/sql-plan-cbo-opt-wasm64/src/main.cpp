#include "catalog.hpp"
#include "query.hpp"
#include "selinger_dp.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

void* operator new(size_t sz) { return glorp_malloc(sz); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }

static const char CATALOG_JSON[] = R"JSON({
  "tables": [
    {
      "name": "region", "rows": 5, "pages": 1, "row_bytes": 120,
      "cols": [
        {"name": "r_key", "min": 1, "max": 5, "ndv": 5, "null_frac": 0.0, "skew": 0},
        {"name": "r_code", "min": 10, "max": 50, "ndv": 5, "null_frac": 0.0, "skew": 0}
      ],
      "indexes": [{"col": "r_key", "clustered": true, "height": 1}]
    },
    {
      "name": "nation", "rows": 25, "pages": 2, "row_bytes": 128,
      "cols": [
        {"name": "n_key", "min": 1, "max": 25, "ndv": 25, "null_frac": 0.0, "skew": 0},
        {"name": "r_key", "min": 1, "max": 5, "ndv": 5, "null_frac": 0.0, "skew": 0}
      ],
      "indexes": [{"col": "n_key", "clustered": true, "height": 1}, {"col": "r_key", "clustered": false, "height": 1}]
    },
    {
      "name": "supplier", "rows": 10000, "pages": 400, "row_bytes": 160,
      "cols": [
        {"name": "s_key", "min": 1, "max": 10000, "ndv": 10000, "null_frac": 0.0, "skew": 0},
        {"name": "n_key", "min": 1, "max": 25, "ndv": 25, "null_frac": 0.0, "skew": 1},
        {"name": "s_bal", "min": -1000, "max": 10000, "ndv": 5000, "null_frac": 0.02, "skew": 1}
      ],
      "indexes": [{"col": "s_key", "clustered": true, "height": 2}, {"col": "n_key", "clustered": false, "height": 2}]
    },
    {
      "name": "customer", "rows": 150000, "pages": 6000, "row_bytes": 180,
      "cols": [
        {"name": "c_key", "min": 1, "max": 150000, "ndv": 150000, "null_frac": 0.0, "skew": 0},
        {"name": "n_key", "min": 1, "max": 25, "ndv": 25, "null_frac": 0.0, "skew": 0},
        {"name": "c_seg", "min": 1, "max": 5, "ndv": 5, "null_frac": 0.0, "skew": 0}
      ],
      "indexes": [{"col": "c_key", "clustered": true, "height": 3}, {"col": "c_seg", "clustered": false, "height": 2}]
    },
    {
      "name": "part", "rows": 200000, "pages": 7500, "row_bytes": 150,
      "cols": [
        {"name": "p_key", "min": 1, "max": 200000, "ndv": 200000, "null_frac": 0.0, "skew": 0},
        {"name": "p_size", "min": 1, "max": 50, "ndv": 50, "null_frac": 0.0, "skew": 0},
        {"name": "p_brand", "min": 1, "max": 25, "ndv": 25, "null_frac": 0.0, "skew": -1}
      ],
      "indexes": [{"col": "p_key", "clustered": true, "height": 3}, {"col": "p_size", "clustered": false, "height": 2}]
    },
    {
      "name": "partsupp", "rows": 800000, "pages": 24000, "row_bytes": 144,
      "cols": [
        {"name": "p_key", "min": 1, "max": 200000, "ndv": 200000, "null_frac": 0.0, "skew": 0},
        {"name": "s_key", "min": 1, "max": 10000, "ndv": 10000, "null_frac": 0.0, "skew": 0},
        {"name": "ps_qty", "min": 1, "max": 9999, "ndv": 9999, "null_frac": 0.0, "skew": 1}
      ],
      "indexes": [{"col": "p_key", "clustered": true, "height": 3}, {"col": "s_key", "clustered": false, "height": 3}]
    },
    {
      "name": "orders", "rows": 1500000, "pages": 45000, "row_bytes": 128,
      "cols": [
        {"name": "o_key", "min": 1, "max": 1500000, "ndv": 1500000, "null_frac": 0.0, "skew": 0},
        {"name": "c_key", "min": 1, "max": 150000, "ndv": 100000, "null_frac": 0.0, "skew": 1},
        {"name": "o_date", "min": 19920101, "max": 19981231, "ndv": 2400, "null_frac": 0.0, "skew": 0},
        {"name": "o_prio", "min": 1, "max": 5, "ndv": 5, "null_frac": 0.0, "skew": 0}
      ],
      "indexes": [{"col": "o_key", "clustered": true, "height": 4}, {"col": "o_date", "clustered": false, "height": 3}, {"col": "c_key", "clustered": false, "height": 3}]
    },
    {
      "name": "lineitem", "rows": 6000000, "pages": 180000, "row_bytes": 140,
      "cols": [
        {"name": "o_key", "min": 1, "max": 1500000, "ndv": 1500000, "null_frac": 0.0, "skew": 0},
        {"name": "p_key", "min": 1, "max": 200000, "ndv": 200000, "null_frac": 0.0, "skew": 0},
        {"name": "s_key", "min": 1, "max": 10000, "ndv": 10000, "null_frac": 0.0, "skew": 0},
        {"name": "l_ship", "min": 19920101, "max": 19981231, "ndv": 2500, "null_frac": 0.0, "skew": 0},
        {"name": "l_qty", "min": 1, "max": 50, "ndv": 50, "null_frac": 0.0, "skew": 1}
      ],
      "indexes": [{"col": "o_key", "clustered": true, "height": 4}, {"col": "p_key", "clustered": false, "height": 4}, {"col": "l_ship", "clustered": false, "height": 3}]
    },
    {
      "name": "warehouse", "rows": 500, "pages": 16, "row_bytes": 96,
      "cols": [
        {"name": "w_key", "min": 1, "max": 500, "ndv": 500, "null_frac": 0.0, "skew": 0},
        {"name": "n_key", "min": 1, "max": 25, "ndv": 25, "null_frac": 0.0, "skew": 0}
      ],
      "indexes": [{"col": "w_key", "clustered": true, "height": 2}]
    },
    {
      "name": "inventory", "rows": 500000, "pages": 12000, "row_bytes": 80,
      "cols": [
        {"name": "w_key", "min": 1, "max": 500, "ndv": 500, "null_frac": 0.0, "skew": 0},
        {"name": "p_key", "min": 1, "max": 200000, "ndv": 200000, "null_frac": 0.0, "skew": 0},
        {"name": "inv_lvl", "min": 0, "max": 1000, "ndv": 1000, "null_frac": 0.05, "skew": -1}
      ],
      "indexes": [{"col": "p_key", "clustered": true, "height": 3}, {"col": "w_key", "clustered": false, "height": 3}]
    },
    {
      "name": "payments", "rows": 1400000, "pages": 32000, "row_bytes": 96,
      "cols": [
        {"name": "o_key", "min": 1, "max": 1500000, "ndv": 1400000, "null_frac": 0.0, "skew": 0},
        {"name": "c_key", "min": 1, "max": 150000, "ndv": 100000, "null_frac": 0.0, "skew": 0},
        {"name": "pay_status", "min": 1, "max": 4, "ndv": 4, "null_frac": 0.0, "skew": 1}
      ],
      "indexes": [{"col": "o_key", "clustered": true, "height": 4}]
    },
    {
      "name": "shipments", "rows": 1200000, "pages": 28000, "row_bytes": 112,
      "cols": [
        {"name": "o_key", "min": 1, "max": 1500000, "ndv": 1200000, "null_frac": 0.0, "skew": 0},
        {"name": "w_key", "min": 1, "max": 500, "ndv": 500, "null_frac": 0.0, "skew": 0},
        {"name": "sh_mode", "min": 1, "max": 7, "ndv": 7, "null_frac": 0.0, "skew": 0}
      ],
      "indexes": [{"col": "o_key", "clustered": true, "height": 4}, {"col": "w_key", "clustered": false, "height": 3}]
    }
  ]
})JSON";

static const char* QUERIES_JSON[4] = {
    // Q0: 8-way TPC-H style join with range selections, equivalence propagation, GROUP BY & ORDER BY
    R"JSON({
      "rels": ["region", "nation", "supplier", "customer", "orders", "lineitem", "part", "partsupp"],
      "sels": [
        {"rel": 0, "col": "r_code", "op": "eq", "val": 20},
        {"rel": 4, "col": "o_date", "op": "range", "lo": 19950101, "hi": 19951231},
        {"rel": 5, "col": "l_qty", "op": "range", "lo": 1, "hi": 20},
        {"rel": 6, "col": "p_size", "op": "eq", "val": 15}
      ],
      "joins": [
        {"lrel": 0, "lcol": "r_key", "rrel": 1, "rcol": "r_key"},
        {"lrel": 1, "lcol": "n_key", "rrel": 2, "rcol": "n_key"},
        {"lrel": 1, "lcol": "n_key", "rrel": 3, "rcol": "n_key"},
        {"lrel": 3, "lcol": "c_key", "rrel": 4, "rcol": "c_key"},
        {"lrel": 4, "lcol": "o_key", "rrel": 5, "rcol": "o_key"},
        {"lrel": 5, "lcol": "p_key", "rrel": 6, "rcol": "p_key"},
        {"lrel": 5, "lcol": "s_key", "rrel": 2, "rcol": "s_key"},
        {"lrel": 6, "lcol": "p_key", "rrel": 7, "rcol": "p_key"},
        {"lrel": 2, "lcol": "s_key", "rrel": 7, "rcol": "s_key"}
      ],
      "order_by": {"rel": 4, "col": "o_key"},
      "group_by": true
    })JSON",

    // Q1: 10-way star + supply-chain fulfillment join (exercises 2^10 DP + bushy trees)
    R"JSON({
      "rels": ["region", "nation", "customer", "orders", "lineitem", "payments", "shipments", "warehouse", "inventory", "part"],
      "sels": [
        {"rel": 2, "col": "c_seg", "op": "eq", "val": 3},
        {"rel": 3, "col": "o_prio", "op": "in", "val": 1, "len": 2},
        {"rel": 5, "col": "pay_status", "op": "eq", "val": 2},
        {"rel": 6, "col": "sh_mode", "op": "range", "lo": 1, "hi": 3},
        {"rel": 8, "col": "inv_lvl", "op": "range", "lo": 10, "hi": 200}
      ],
      "joins": [
        {"lrel": 0, "lcol": "r_key", "rrel": 1, "rcol": "r_key"},
        {"lrel": 1, "lcol": "n_key", "rrel": 2, "rcol": "n_key"},
        {"lrel": 2, "lcol": "c_key", "rrel": 3, "rcol": "c_key"},
        {"lrel": 3, "lcol": "o_key", "rrel": 4, "rcol": "o_key"},
        {"lrel": 3, "lcol": "o_key", "rrel": 5, "rcol": "o_key"},
        {"lrel": 3, "lcol": "o_key", "rrel": 6, "rcol": "o_key"},
        {"lrel": 6, "lcol": "w_key", "rrel": 7, "rcol": "w_key"},
        {"lrel": 7, "lcol": "w_key", "rrel": 8, "rcol": "w_key"},
        {"lrel": 4, "lcol": "p_key", "rrel": 9, "rcol": "p_key"},
        {"lrel": 8, "lcol": "p_key", "rrel": 9, "rcol": "p_key"}
      ],
      "order_by": {"rel": 3, "col": "o_key"},
      "group_by": false
    })JSON",

    // Q2: 6-way point-lookup index-nested-loop friendly query
    R"JSON({
      "rels": ["customer", "orders", "lineitem", "part", "supplier", "nation"],
      "sels": [
        {"rel": 0, "col": "c_key", "op": "eq", "val": 12345},
        {"rel": 1, "col": "o_date", "op": "range", "lo": 19960101, "hi": 19960331}
      ],
      "joins": [
        {"lrel": 0, "lcol": "c_key", "rrel": 1, "rcol": "c_key"},
        {"lrel": 1, "lcol": "o_key", "rrel": 2, "rcol": "o_key"},
        {"lrel": 2, "lcol": "p_key", "rrel": 3, "rcol": "p_key"},
        {"lrel": 2, "lcol": "s_key", "rrel": 4, "rcol": "s_key"},
        {"lrel": 4, "lcol": "n_key", "rrel": 5, "rcol": "n_key"}
      ],
      "order_by": {"rel": 1, "col": "o_key"},
      "group_by": false
    })JSON",

    // Q3: 11-way full schema analytics query (stress tests 2^11 = 2048 DP table)
    R"JSON({
      "rels": ["region", "nation", "supplier", "partsupp", "part", "inventory", "warehouse", "shipments", "orders", "payments", "customer"],
      "sels": [
        {"rel": 4, "col": "p_brand", "op": "range", "lo": 5, "hi": 12},
        {"rel": 6, "col": "w_key", "op": "range", "lo": 1, "hi": 50},
        {"rel": 8, "col": "o_date", "op": "range", "lo": 19940101, "hi": 19961231},
        {"rel": 10, "col": "c_seg", "op": "eq", "val": 1}
      ],
      "joins": [
        {"lrel": 0, "lcol": "r_key", "rrel": 1, "rcol": "r_key"},
        {"lrel": 1, "lcol": "n_key", "rrel": 2, "rcol": "n_key"},
        {"lrel": 2, "lcol": "s_key", "rrel": 3, "rcol": "s_key"},
        {"lrel": 3, "lcol": "p_key", "rrel": 4, "rcol": "p_key"},
        {"lrel": 4, "lcol": "p_key", "rrel": 5, "rcol": "p_key"},
        {"lrel": 5, "lcol": "w_key", "rrel": 6, "rcol": "w_key"},
        {"lrel": 6, "lcol": "w_key", "rrel": 7, "rcol": "w_key"},
        {"lrel": 7, "lcol": "o_key", "rrel": 8, "rcol": "o_key"},
        {"lrel": 8, "lcol": "o_key", "rrel": 9, "rcol": "o_key"},
        {"lrel": 8, "lcol": "c_key", "rrel": 10, "rcol": "c_key"}
      ],
      "order_by": {"rel": 8, "col": "o_key"},
      "group_by": true
    })JSON"
};

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    Catalog cat;
    if (!cat.load_from_json(CATALOG_JSON, sizeof(CATALOG_JSON) - 1)) {
        return 0ULL;
    }

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, cat.num_tables);

    for (uint32_t qi = 0; qi < 4; qi++) {
        QuerySpec q;
        if (!q.load_from_json(cat, QUERIES_JSON[qi], strlen(QUERIES_JSON[qi]))) {
            return 0ULL;
        }
        OptStats st = optimize_query_selinger(cat, q);
        uint32_t full_mask = (1u << q.num_rels) - 1u;
        bool valid = verify_plan_tree(st.best_plan, full_mask);

        h = glorp_fnv1a64_u64(h, valid ? 1ULL : 0ULL);
        h = glorp_fnv1a64_u64(h, st.subsets_explored);
        h = glorp_fnv1a64_u64(h, st.plans_considered);
        h = glorp_fnv1a64_u64(h, st.bushy_splits);
        h = glorp_fnv1a64_u64(h, st.pushed_preds);
        h = glorp_fnv1a64_u64(h, st.index_scans_chosen);
        h = glorp_fnv1a64_u64(h, st.hash_joins_chosen);
        h = glorp_fnv1a64_u64(h, st.merge_joins_chosen);
        h = glorp_fnv1a64_u64(h, st.inlj_chosen);
        h = glorp_fnv1a64_u64(h, hash_plan_tree(st.best_plan));
        if (st.best_plan) {
            uint64_t qcost = static_cast<uint64_t>(st.best_plan->total_cost * 100.0);
            uint64_t qrows = static_cast<uint64_t>(st.best_plan->est_rows * 100.0);
            h = glorp_fnv1a64_u64(h, qcost);
            h = glorp_fnv1a64_u64(h, qrows);
        }
    }

    return XXH64(&h, sizeof(h), 0x123456789ABCDEF0ULL);
}
