#include "sql_ir.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static void populate_db(sqlvec::ColumnarDB &db) {
    uint64_t rng = 0x243F6A8885A308D3ULL;
    for (uint32_t i = 0; i < sqlvec::CUST_ROWS; i++) {
        db.cust_custkey[i] = (int32_t)(i + 1);
        db.cust_segment[i] = (int32_t)(glorp_splitmix64(&rng) % 5);
        db.cust_tier[i] = (int32_t)(glorp_splitmix64(&rng) % 3);
    }
    for (uint32_t i = 0; i < sqlvec::ORDERS_ROWS; i++) {
        db.ord_orderkey[i] = (int32_t)(i + 1);
        db.ord_custkey[i] = (int32_t)((glorp_splitmix64(&rng) % sqlvec::CUST_ROWS) + 1);
        db.ord_status[i] = (int32_t)(glorp_splitmix64(&rng) % 4);
        db.ord_total[i] = (float)(int32_t)((glorp_splitmix64(&rng) % 40) + 10) * 0.5f;
    }
    for (uint32_t i = 0; i < sqlvec::LINEITEM_ROWS; i++) {
        db.li_orderkey[i] = (int32_t)((glorp_splitmix64(&rng) % sqlvec::ORDERS_ROWS) + 1);
        db.li_partkey[i] = (int32_t)((glorp_splitmix64(&rng) % 64) + 1);
        db.li_qty[i] = (int32_t)((glorp_splitmix64(&rng) % 45) + 1);
        /* Exact dyadic floats so f32x4.relaxed_madd is bit-exact across engines */
        db.li_price[i] = (float)(int32_t)((glorp_splitmix64(&rng) % 32) + 4) * 0.5f;
        db.li_discount[i] = (float)(int32_t)((glorp_splitmix64(&rng) % 4) + 1) * 0.25f;
        db.li_tax[i] = (float)(int32_t)(glorp_splitmix64(&rng) % 4) * 0.125f;
        db.li_flag[i] = (int32_t)(glorp_splitmix64(&rng) % 4);
    }
}

/* Force extended-const global pointer-offset arithmetic when compiled with -mextended-const */
static const char *const kQueries[] = {
    "SELECT SUM_FMA l.price FROM lineitem l WHERE l.qty > 12 AND l.discount >= 0.5 GROUP BY l.flag",
    "SELECT SUM_FMA l.price FROM lineitem l JOIN orders o ON l.orderkey = o.orderkey WHERE o.status = 1 AND l.qty < 35 GROUP BY l.flag",
    "SELECT SUM_I32 CASE_SEL 20 DOT_SCORE l.qty FROM lineitem l JOIN orders o ON l.orderkey = o.orderkey WHERE o.custkey > 10 AND l.partkey < 48 GROUP BY l.partkey",
    "SELECT MAX_I32 CASE_SEL 15 l.qty FROM lineitem l WHERE l.flag = 2 AND l.price > 5.0 GROUP BY l.partkey",
    "SELECT COUNT l.orderkey FROM lineitem l JOIN orders o ON l.orderkey = o.orderkey WHERE o.total > 8.0 AND l.qty >= 10 GROUP BY l.flag",
};

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    sqlvec::ColumnarDB *db = (sqlvec::ColumnarDB *)glorp_malloc(sizeof(sqlvec::ColumnarDB));
    sqlvec::ColumnarDB *db_copy = (sqlvec::ColumnarDB *)glorp_malloc(sizeof(sqlvec::ColumnarDB));
    populate_db(*db);
    /* Exercise bulk-memory copy on columnar table snapshot */
    memcpy(db_copy, db, sizeof(sqlvec::ColumnarDB));

    sqlvec::ParsedQuery q{};
    sqlvec::CompiledPlan plan{};
    uint64_t acc = 0xcbf29ce484222325ULL;
    uint32_t compiled_ok = 0;

    for (uint32_t qi = 0; qi < 5; qi++) {
        if (sqlvec::parse_sql_query(kQueries[qi], q)) {
            compiled_ok++;
            sqlvec::compile_to_vector_dag(q, plan);
            uint64_t res = sqlvec::execute_compiled_plan(plan, *db_copy);
            acc = glorp_fnv1a64_u64(acc, res);
            acc = glorp_fnv1a64_u64(acc, (uint64_t)plan.stage_count | ((uint64_t)plan.pushed_predicates << 8) | ((uint64_t)plan.fma_ops_emitted << 16));
            acc = XXH64(&plan, sizeof(plan), acc);
        }
    }

    acc = glorp_fnv1a64_u64(acc, compiled_ok);
    return acc;
}
