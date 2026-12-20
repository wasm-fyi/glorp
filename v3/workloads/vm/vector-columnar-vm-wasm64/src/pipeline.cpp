#include "vector.hpp"
#include "yyjson.h"
#include "xxhash.h"

namespace colvm {

void Database::init_tpch_like() {
    uint64_t rng = 0x243f6a8885a308d3ULL;

    // Customer: 1024 rows [custkey, mktsegment, nationkey]
    const DType cust_types[3] = {DType::INT32, DType::INT32, DType::INT32};
    customer.alloc(1024, 3, cust_types);
    for (uint32_t i = 0; i < 1024; ++i) {
        uint64_t r = glorp_splitmix64(&rng);
        customer.col_i32[0][i] = static_cast<int32_t>(i + 1);
        customer.col_i32[1][i] = static_cast<int32_t>(r % 5ULL);       // mktsegment 0..4
        customer.col_i32[2][i] = static_cast<int32_t>((r >> 8) % 25ULL); // nationkey 0..24
    }

    // Orders: 4096 rows [orderkey, custkey, orderdate, shippriority]
    const DType ord_types[4] = {DType::INT32, DType::INT32, DType::INT32, DType::INT32};
    orders.alloc(4096, 4, ord_types);
    for (uint32_t i = 0; i < 4096; ++i) {
        uint64_t r = glorp_splitmix64(&rng);
        orders.col_i32[0][i] = static_cast<int32_t>(i + 1);
        orders.col_i32[1][i] = static_cast<int32_t>((r % 1024ULL) + 1ULL);
        orders.col_i32[2][i] = static_cast<int32_t>(19920101 + ((r >> 12) % 2400ULL));
        orders.col_i32[3][i] = static_cast<int32_t>((r >> 24) & 7ULL);
    }

    // LineItem: 16384 rows [orderkey, qty, returnflag, linestatus, shipdate, price, discount, tax]
    const DType li_types[8] = {
        DType::INT32, DType::INT32, DType::INT32, DType::INT32,
        DType::INT32, DType::FLOAT32, DType::FLOAT32, DType::FLOAT32
    };
    lineitem.alloc(16384, 8, li_types);
    for (uint32_t i = 0; i < 16384; ++i) {
        uint64_t r = glorp_splitmix64(&rng);
        lineitem.col_i32[0][i] = static_cast<int32_t>((r % 4096ULL) + 1ULL);
        lineitem.col_i32[1][i] = static_cast<int32_t>((r >> 12) % 50ULL) + 1;
        lineitem.col_i32[2][i] = static_cast<int32_t>((r >> 18) % 3ULL);  // 0=A,1=N,2=R
        lineitem.col_i32[3][i] = static_cast<int32_t>((r >> 21) & 1ULL);  // 0=F,1=O
        lineitem.col_i32[4][i] = static_cast<int32_t>(19920101 + ((r >> 24) % 2600ULL));
        lineitem.col_f32[5][i] = static_cast<float>(((r >> 32) % 900ULL) + 100) * 0.25f;
        lineitem.col_f32[6][i] = static_cast<float>((r >> 42) % 11ULL) * 0.01f;
        lineitem.col_f32[7][i] = static_cast<float>((r >> 48) % 9ULL) * 0.01f;
    }
}

static const char* QUERY_PLANS_JSON = R"({
  "plans": [
    {
      "id": "Q6_FILTER_GLOBAL_AGG",
      "ship_lo": 19930101,
      "ship_hi": 19940101,
      "disc_lo": 0.04,
      "disc_hi": 0.08,
      "qty_lt": 26
    },
    {
      "id": "Q1_FILTER_HASH_AGG",
      "ship_le": 19980902,
      "hash_cap": 64
    },
    {
      "id": "Q3_STAR_JOIN_AGG",
      "mktsegment": 2,
      "order_lt": 19950315,
      "ship_gt": 19940101,
      "hash_cap": 256
    }
  ]
})";

static inline uint64_t f64_bits(double d) {
    uint64_t u = 0;
    memcpy(&u, &d, 8);
    return (u == 0x8000000000000000ULL) ? 0ULL : u;
}

uint64_t execute_sql_plans(const Database& db) {
    yyjson_doc* doc = yyjson_read(QUERY_PLANS_JSON, strlen(QUERY_PLANS_JSON), 0);
    if (!doc) return 0xDEAD0010ULL;

    yyjson_val* root = yyjson_doc_get_root(doc);
    yyjson_val* plans = yyjson_obj_get(root, "plans");

    DataChunk* chunk = static_cast<DataChunk*>(glorp_malloc(sizeof(DataChunk)));
    DataChunk* scratch = static_cast<DataChunk*>(glorp_malloc(sizeof(DataChunk)));
    uint64_t checksum = glorp_fnv1a64_init();

    // === Plan 0: Q6 Vectorized Filter + Projection + Global Agg ===
    {
        yyjson_val* q6 = yyjson_arr_get(plans, 0);
        int32_t ship_lo = static_cast<int32_t>(yyjson_get_int(yyjson_obj_get(q6, "ship_lo")));
        int32_t ship_hi = static_cast<int32_t>(yyjson_get_int(yyjson_obj_get(q6, "ship_hi")));
        float disc_lo = static_cast<float>(yyjson_get_real(yyjson_obj_get(q6, "disc_lo")));
        float disc_hi = static_cast<float>(yyjson_get_real(yyjson_obj_get(q6, "disc_hi")));
        int32_t qty_lt = static_cast<int32_t>(yyjson_get_int(yyjson_obj_get(q6, "qty_lt")));

        GlobalAggResult acc{0, 0.0, 0.0, 0.0, 2147483647, -2147483647 - 1, 0};
        ColumnVector& tmp_dp = scratch->cols[0];
        ColumnVector& tmp_ch = scratch->cols[1];

        for (uint32_t base = 0; base < db.lineitem.num_rows; base += VECTOR_SIZE) {
            db.lineitem.read_chunk(base, *chunk);
            chunk->sel.set_identity(chunk->count);
            chunk->has_sel = true;

            filter_i32_simd(chunk->cols[4], CmpOp::BETWEEN, ship_lo, ship_hi, chunk->sel, false);
            filter_i32_simd(chunk->cols[1], CmpOp::LT, qty_lt, 0, chunk->sel, true);
            filter_f32_simd(chunk->cols[6], CmpOp::BETWEEN, disc_lo, disc_hi, chunk->sel, true);

            project_disc_revenue_simd(
                chunk->cols[5], chunk->cols[6], chunk->cols[7],
                tmp_dp, tmp_ch, &chunk->sel, chunk->count
            );
            chunk->cols[6] = tmp_dp;
            chunk->cols[7] = tmp_ch;
            agg_global_chunk_simd(*chunk, 1, 5, 6, 7, acc);
        }

        // Scalar cross-check for Q6 count and sum_qty
        int64_t scalar_qty = 0;
        uint64_t scalar_cnt = 0;
        for (uint32_t r = 0; r < db.lineitem.num_rows; ++r) {
            int32_t sd = db.lineitem.col_i32[4][r];
            int32_t qt = db.lineitem.col_i32[1][r];
            float dc = db.lineitem.col_f32[6][r];
            if (sd >= ship_lo && sd <= ship_hi && qt < qty_lt && dc >= disc_lo && dc <= disc_hi) {
                scalar_qty += qt;
                scalar_cnt += 1;
            }
        }
        if (scalar_qty != acc.sum_qty || scalar_cnt != acc.count) {
            yyjson_doc_free(doc);
            return 0xDEAD0011ULL;
        }

        checksum = glorp_fnv1a64_u64(checksum, static_cast<uint64_t>(acc.sum_qty));
        checksum = glorp_fnv1a64_u64(checksum, acc.count);
        checksum = glorp_fnv1a64_u64(checksum, f64_bits(acc.sum_disc_price));
    }

    // === Plan 1: Q1 Vectorized Filter + Expr Projection + Grouped HashAgg ===
    {
        yyjson_val* q1 = yyjson_arr_get(plans, 1);
        int32_t ship_le = static_cast<int32_t>(yyjson_get_int(yyjson_obj_get(q1, "ship_le")));
        uint32_t hcap = static_cast<uint32_t>(yyjson_get_int(yyjson_obj_get(q1, "hash_cap")));

        HashAggTable agg;
        agg.init(hcap, 32);
        ColumnVector& tmp_dp = scratch->cols[0];
        ColumnVector& tmp_ch = scratch->cols[1];
        ColumnVector& tmp_score = scratch->cols[2];

        for (uint32_t base = 0; base < db.lineitem.num_rows; base += VECTOR_SIZE) {
            db.lineitem.read_chunk(base, *chunk);
            chunk->sel.set_identity(chunk->count);
            chunk->has_sel = true;

            filter_i32_simd(chunk->cols[4], CmpOp::LE, ship_le, 0, chunk->sel, false);
            project_disc_revenue_simd(
                chunk->cols[5], chunk->cols[6], chunk->cols[7],
                tmp_dp, tmp_ch, &chunk->sel, chunk->count
            );
            project_linear_i32_simd(chunk->cols[1], chunk->cols[2], 3, 7, 1, tmp_score, chunk->count);
            agg.aggregate_chunk(
                chunk->cols[2], chunk->cols[3],
                chunk->cols[1], tmp_dp, tmp_ch,
                &chunk->sel, chunk->count
            );
            checksum = glorp_fnv1a64_u64(checksum, static_cast<uint64_t>(tmp_score.i32[0]));
        }

        // Canonical sort groups by (key0, key1) for deterministic checksum
        for (uint32_t i = 0; i < agg.num_groups; ++i) {
            for (uint32_t j = i + 1; j < agg.num_groups; ++j) {
                if (agg.groups[j].key0 < agg.groups[i].key0 ||
                    (agg.groups[j].key0 == agg.groups[i].key0 && agg.groups[j].key1 < agg.groups[i].key1)) {
                    AggGroup tmp = agg.groups[i];
                    agg.groups[i] = agg.groups[j];
                    agg.groups[j] = tmp;
                }
            }
        }
        for (uint32_t i = 0; i < agg.num_groups; ++i) {
            const AggGroup& g = agg.groups[i];
            checksum = glorp_fnv1a64_u64(checksum, static_cast<uint64_t>(g.sum_qty));
            checksum = glorp_fnv1a64_u64(checksum, g.count);
            checksum = glorp_fnv1a64_u64(checksum, static_cast<uint64_t>(g.min_qty));
            checksum = glorp_fnv1a64_u64(checksum, static_cast<uint64_t>(g.max_qty));
            checksum = glorp_fnv1a64_u64(checksum, f64_bits(g.sum_disc_price));
        }
    }

    // === Plan 2: Q3 Multi-Table Hash Join (Customer -> Orders -> LineItem) + HashAgg ===
    {
        yyjson_val* q3 = yyjson_arr_get(plans, 2);
        int32_t mktseg = static_cast<int32_t>(yyjson_get_int(yyjson_obj_get(q3, "mktsegment")));
        int32_t ord_lt = static_cast<int32_t>(yyjson_get_int(yyjson_obj_get(q3, "order_lt")));
        int32_t ship_gt = static_cast<int32_t>(yyjson_get_int(yyjson_obj_get(q3, "ship_gt")));
        uint32_t hcap = static_cast<uint32_t>(yyjson_get_int(yyjson_obj_get(q3, "hash_cap")));

        // Build HashJoinTables on Customer(custkey) and Orders(orderkey)
        HashJoinTable hj_cust;
        hj_cust.build(db.customer, 0, 1, 2); // key=custkey, p0=mktsegment, p1=nationkey

        HashJoinTable hj_ord;
        hj_ord.build(db.orders, 0, 1, 2); // key=orderkey, p0=custkey, p1=orderdate

        HashAggTable agg;
        agg.init(hcap, 256);

        uint16_t* probe_idx1 = static_cast<uint16_t*>(glorp_malloc(VECTOR_SIZE * sizeof(uint16_t)));
        uint32_t* build_row1 = static_cast<uint32_t*>(glorp_malloc(VECTOR_SIZE * sizeof(uint32_t)));
        uint16_t* probe_idx2 = static_cast<uint16_t*>(glorp_malloc(VECTOR_SIZE * sizeof(uint16_t)));
        uint32_t* build_row2 = static_cast<uint32_t*>(glorp_malloc(VECTOR_SIZE * sizeof(uint32_t)));

        ColumnVector& v_custkey = scratch->cols[0];
        ColumnVector& v_nation  = scratch->cols[1];
        ColumnVector& v_orddate = scratch->cols[2];
        ColumnVector& v_qty     = scratch->cols[3];
        ColumnVector& v_dp      = scratch->cols[4];
        ColumnVector& v_ch      = scratch->cols[5];
        DataChunk* q3_out = static_cast<DataChunk*>(glorp_malloc(sizeof(DataChunk)));

        for (uint32_t base = 0; base < db.lineitem.num_rows; base += VECTOR_SIZE) {
            db.lineitem.read_chunk(base, *chunk);
            chunk->sel.set_identity(chunk->count);
            chunk->has_sel = true;
            filter_i32_simd(chunk->cols[4], CmpOp::GT, ship_gt, 0, chunk->sel, false);
            project_disc_revenue_simd(
                chunk->cols[5], chunk->cols[6], chunk->cols[7],
                v_dp, v_ch, &chunk->sel, chunk->count
            );

            // Probe Orders on orderkey
            uint32_t cpos1 = 0, cchain1 = 0xFFFFFFFFu;
            while (true) {
                uint16_t m1 = hj_ord.probe_chunk(
                    chunk->cols[0], &chunk->sel, chunk->count,
                    probe_idx1, build_row1, cpos1, cchain1
                );
                if (m1 == 0) break;

                // Gather orderdate + custkey and filter orderdate < ord_lt
                SelectionVector sel_ord;
                sel_ord.count = m1;
                v_custkey.init(DType::INT32);
                v_orddate.init(DType::INT32);
                for (uint16_t i = 0; i < m1; ++i) {
                    sel_ord.idx[i] = i;
                    uint32_t orow = build_row1[i];
                    v_custkey.i32[i] = db.orders.col_i32[1][orow];
                    v_orddate.i32[i] = db.orders.col_i32[2][orow];
                }
                filter_i32_simd(v_orddate, CmpOp::LT, ord_lt, 0, sel_ord, false);
                if (sel_ord.count == 0) continue;

                // Probe Customer on custkey
                uint32_t cpos2 = 0, cchain2 = 0xFFFFFFFFu;
                while (true) {
                    uint16_t m2 = hj_cust.probe_chunk(
                        v_custkey, &sel_ord, m1,
                        probe_idx2, build_row2, cpos2, cchain2
                    );
                    if (m2 == 0) break;

                    // Filter mktsegment == mktseg and gather LineItem cols for HashAgg
                    SelectionVector sel_final;
                    sel_final.count = 0;
                    v_nation.init(DType::INT32);
                    v_qty.init(DType::INT32);
                    ColumnVector& v_shipyr = q3_out->cols[0];
                    ColumnVector& v_fdp    = q3_out->cols[1];
                    ColumnVector& v_fch    = q3_out->cols[2];
                    v_shipyr.init(DType::INT32);
                    v_fdp.init(DType::FLOAT32);
                    v_fch.init(DType::FLOAT32);

                    for (uint16_t j = 0; j < m2; ++j) {
                        uint32_t crow = build_row2[j];
                        if (db.customer.col_i32[1][crow] != mktseg) continue;
                        uint16_t ord_local = probe_idx2[j];
                        uint16_t li_row = probe_idx1[ord_local];
                        uint16_t idx = sel_final.count;
                        sel_final.idx[idx] = idx;
                        sel_final.count++;
                        v_nation.i32[idx] = db.customer.col_i32[2][crow];
                        v_shipyr.i32[idx] = db.orders.col_i32[3][build_row1[ord_local]];
                        v_qty.i32[idx] = chunk->cols[1].i32[li_row];
                        v_fdp.f32[idx] = v_dp.f32[li_row];
                        v_fch.f32[idx] = v_ch.f32[li_row];
                    }

                    if (sel_final.count > 0) {
                        agg.aggregate_chunk(
                            v_nation, v_shipyr, v_qty, v_fdp, v_fch,
                            &sel_final, sel_final.count
                        );
                    }
                }
            }
        }

        // Canonical sort Q3 groups & fold into checksum
        for (uint32_t i = 0; i < agg.num_groups; ++i) {
            for (uint32_t j = i + 1; j < agg.num_groups; ++j) {
                if (agg.groups[j].key0 < agg.groups[i].key0 ||
                    (agg.groups[j].key0 == agg.groups[i].key0 && agg.groups[j].key1 < agg.groups[i].key1)) {
                    AggGroup tmp = agg.groups[i];
                    agg.groups[i] = agg.groups[j];
                    agg.groups[j] = tmp;
                }
            }
        }
        checksum = glorp_fnv1a64_u64(checksum, agg.num_groups);
        for (uint32_t i = 0; i < agg.num_groups; ++i) {
            const AggGroup& g = agg.groups[i];
            checksum = glorp_fnv1a64_u64(checksum, static_cast<uint64_t>(g.sum_qty));
            checksum = glorp_fnv1a64_u64(checksum, f64_bits(g.sum_disc_price));
        }
    }

    yyjson_doc_free(doc);
    return XXH64(&checksum, sizeof(checksum), 0x517cc1b727220a95ULL);
}

} // namespace colvm
