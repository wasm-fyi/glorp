#include "sql_ir.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>
#include <wasm_simd128.h>

namespace sqlvec {

static constexpr uint32_t HT_SIZE = 512; // power of 2
static constexpr uint32_t GRP_SLOTS = 64;

struct HashSlot {
    int32_t key;
    uint32_t row_idx;
    uint8_t occupied;
};

struct AggBucket {
    float sum_f;
    int64_t sum_i;
    int32_t max_i;
    uint32_t count;
};

static const int32_t *get_i32_col(const ColumnarDB &db, uint8_t tbl, uint8_t col) {
    if (tbl == TBL_LINEITEM) {
        if (col == COL_ORDERKEY) return db.li_orderkey;
        if (col == COL_PARTKEY)  return db.li_partkey;
        if (col == COL_QTY)      return db.li_qty;
        return db.li_flag;
    }
    if (tbl == TBL_ORDERS) {
        if (col == COL_ORDERKEY) return db.ord_orderkey;
        if (col == COL_CUSTKEY)  return db.ord_custkey;
        return db.ord_status;
    }
    if (col == COL_CUSTKEY) return db.cust_custkey;
    if (col == COL_SEGMENT) return db.cust_segment;
    return db.cust_tier;
}

static const float *get_f32_col(const ColumnarDB &db, uint8_t tbl, uint8_t col) {
    if (tbl == TBL_LINEITEM) {
        if (col == COL_PRICE)    return db.li_price;
        if (col == COL_DISCOUNT) return db.li_discount;
        return db.li_tax;
    }
    return db.ord_total;
}

static uint32_t table_len(uint8_t tbl) {
    if (tbl == TBL_LINEITEM) return LINEITEM_ROWS;
    if (tbl == TBL_ORDERS)   return ORDERS_ROWS;
    return CUST_ROWS;
}

uint64_t execute_compiled_plan(const CompiledPlan &plan, const ColumnarDB &db) {
    HashSlot *ht = (HashSlot *)glorp_calloc(HT_SIZE, sizeof(HashSlot));
    AggBucket *aggs = (AggBucket *)glorp_calloc(GRP_SLOTS, sizeof(AggBucket));
    for (uint32_t g = 0; g < GRP_SLOTS; g++) {
        aggs[g].max_i = -2147483647;
    }

    alignas(16) uint8_t sel_mask[BATCH_SIZE];
    alignas(16) float vec_rev[BATCH_SIZE];
    alignas(16) int32_t vec_quant[BATCH_SIZE];
    alignas(16) int32_t vec_case[BATCH_SIZE];
    alignas(16) int32_t vec_dot[BATCH_SIZE];
    alignas(16) uint32_t join_build_row[BATCH_SIZE];

    for (uint32_t si = 0; si < plan.stage_count; si++) {
        const PipelineStage &st = plan.stages[si];
        uint32_t total_rows = table_len(st.scan_tbl);

        for (uint32_t base = 0; base < total_rows; base += BATCH_SIZE) {
            uint32_t batch_n = total_rows - base;
            if (batch_n > BATCH_SIZE) batch_n = BATCH_SIZE;

            memset(sel_mask, 1, batch_n);
            memset(vec_rev, 0, sizeof(vec_rev));
            memset(vec_quant, 0, sizeof(vec_quant));
            memset(vec_case, 0, sizeof(vec_case));
            memset(vec_dot, 0, sizeof(vec_dot));
            memset(join_build_row, 0, sizeof(join_build_row));

            for (uint32_t ip = 0; ip < st.insn_count; ip++) {
                const VecInsn &ins = st.insns[ip];
                switch (ins.op) {
                    case OP_SCAN_BATCH:
                        break;

                    case OP_FILTER_I32: {
                        const int32_t *col = get_i32_col(db, ins.tbl, ins.col) + base;
                        v128_t v_imm = wasm_i32x4_splat(ins.imm_i);
                        for (uint32_t i = 0; i < batch_n; i += 4) {
                            v128_t v = wasm_v128_load(&col[i]);
                            v128_t cmp;
                            if (ins.aux == F_GT) cmp = wasm_i32x4_gt(v, v_imm);
                            else if (ins.aux == F_LT) cmp = wasm_i32x4_lt(v, v_imm);
                            else if (ins.aux == F_GE) cmp = wasm_i32x4_ge(v, v_imm);
                            else cmp = wasm_i32x4_eq(v, v_imm);
                            int32_t m0 = wasm_i32x4_extract_lane(cmp, 0);
                            int32_t m1 = wasm_i32x4_extract_lane(cmp, 1);
                            int32_t m2 = wasm_i32x4_extract_lane(cmp, 2);
                            int32_t m3 = wasm_i32x4_extract_lane(cmp, 3);
                            if (!m0) sel_mask[i] = 0;
                            if (!m1) sel_mask[i + 1] = 0;
                            if (!m2) sel_mask[i + 2] = 0;
                            if (!m3) sel_mask[i + 3] = 0;
                        }
                        break;
                    }

                    case OP_FILTER_F32: {
                        const float *col = get_f32_col(db, ins.tbl, ins.col) + base;
                        v128_t v_imm = wasm_f32x4_splat(ins.imm_f);
                        for (uint32_t i = 0; i < batch_n; i += 4) {
                            v128_t v = wasm_v128_load(&col[i]);
                            v128_t cmp;
                            if (ins.aux == F_GT) cmp = wasm_f32x4_gt(v, v_imm);
                            else if (ins.aux == F_LT) cmp = wasm_f32x4_lt(v, v_imm);
                            else if (ins.aux == F_GE) cmp = wasm_f32x4_ge(v, v_imm);
                            else cmp = wasm_f32x4_eq(v, v_imm);
                            if (!wasm_i32x4_extract_lane(cmp, 0)) sel_mask[i] = 0;
                            if (!wasm_i32x4_extract_lane(cmp, 1)) sel_mask[i + 1] = 0;
                            if (!wasm_i32x4_extract_lane(cmp, 2)) sel_mask[i + 2] = 0;
                            if (!wasm_i32x4_extract_lane(cmp, 3)) sel_mask[i + 3] = 0;
                        }
                        break;
                    }

                    case OP_HASH_BUILD: {
                        const int32_t *kcol = get_i32_col(db, ins.tbl, ins.col) + base;
                        for (uint32_t i = 0; i < batch_n; i++) {
                            if (!sel_mask[i]) continue;
                            int32_t key = kcol[i];
                            uint32_t h = XXH32(&key, sizeof(key), 0x517cc1b7u) & (HT_SIZE - 1);
                            while (ht[h].occupied) h = (h + 1) & (HT_SIZE - 1);
                            ht[h] = HashSlot{key, base + i, 1};
                        }
                        break;
                    }

                    case OP_HASH_PROBE: {
                        const int32_t *kcol = get_i32_col(db, ins.tbl, ins.col) + base;
                        for (uint32_t i = 0; i < batch_n; i++) {
                            if (!sel_mask[i]) continue;
                            int32_t key = kcol[i];
                            uint32_t h = XXH32(&key, sizeof(key), 0x517cc1b7u) & (HT_SIZE - 1);
                            bool found = false;
                            while (ht[h].occupied) {
                                if (ht[h].key == key) {
                                    join_build_row[i] = ht[h].row_idx;
                                    found = true;
                                    break;
                                }
                                h = (h + 1) & (HT_SIZE - 1);
                            }
                            if (!found) sel_mask[i] = 0;
                        }
                        break;
                    }

                    case OP_EVAL_REVENUE_FMA: {
                        const float *p = db.li_price + base;
                        const float *d = db.li_discount + base;
                        const float *t = db.li_tax + base;
                        for (uint32_t i = 0; i < batch_n; i += 4) {
                            v128_t vp = wasm_v128_load(&p[i]);
                            v128_t vd = wasm_v128_load(&d[i]);
                            v128_t vt = wasm_v128_load(&t[i]);
                            /* Exact dyadic FMA: revenue = price * discount + tax */
                            v128_t vr = wasm_f32x4_relaxed_madd(vp, vd, vt);
                            wasm_v128_store(&vec_rev[i], vr);
                        }
                        break;
                    }

                    case OP_EVAL_TRUNC_QUANT: {
                        for (uint32_t i = 0; i < batch_n; i += 4) {
                            v128_t vr = wasm_v128_load(&vec_rev[i]);
                            v128_t vq = wasm_i32x4_relaxed_trunc_f32x4(vr);
                            wasm_v128_store(&vec_quant[i], vq);
                        }
                        break;
                    }

                    case OP_EVAL_CASE_SELECT: {
                        const int32_t *qty = db.li_qty + base;
                        const int32_t *pk = db.li_partkey + base;
                        v128_t v_th = wasm_i32x4_splat(ins.imm_i);
                        v128_t v_hi = wasm_i32x4_splat(100);
                        for (uint32_t i = 0; i < batch_n; i += 4) {
                            v128_t vq = wasm_v128_load(&qty[i]);
                            v128_t vp = wasm_v128_load(&pk[i]);
                            v128_t mask = wasm_i32x4_gt(vq, v_th);
                            v128_t sel = wasm_i32x4_relaxed_laneselect(v_hi, vp, mask);
                            wasm_v128_store(&vec_case[i], sel);
                        }
                        break;
                    }

                    case OP_EVAL_DOT_SCORE: {
                        alignas(16) int8_t feat_a[16];
                        alignas(16) int8_t feat_b[16];
                        for (uint32_t i = 0; i < batch_n; i += 4) {
                            for (uint32_t k = 0; k < 4; k++) {
                                int32_t q = db.li_qty[base + i + k] & 31;
                                int32_t fl = db.li_flag[base + i + k] & 7;
                                feat_a[k * 4 + 0] = (int8_t)(q - 10);
                                feat_a[k * 4 + 1] = (int8_t)(fl + 1);
                                feat_a[k * 4 + 2] = (int8_t)((db.li_partkey[base + i + k] & 15) - 7);
                                feat_a[k * 4 + 3] = 2;
                                // Keep feat_b in [0, 127] for cross-engine determinism
                                feat_b[k * 4 + 0] = 3;
                                feat_b[k * 4 + 1] = 5;
                                feat_b[k * 4 + 2] = 2;
                                feat_b[k * 4 + 3] = 7;
                            }
                            v128_t va = wasm_v128_load(feat_a);
                            v128_t vb = wasm_v128_load(feat_b);
                            v128_t vc = wasm_v128_load(&db.li_qty[base + i]);
                            v128_t vd = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(va, vb, vc);
                            wasm_v128_store(&vec_dot[i], vd);
                        }
                        break;
                    }

                    case OP_HASH_AGG: {
                        const int32_t *gcol = (ins.col == 0xffu) ? nullptr : get_i32_col(db, ins.tbl, ins.col);
                        for (uint32_t i = 0; i < batch_n; i++) {
                            if (!sel_mask[i]) continue;
                            uint32_t g = gcol ? ((uint32_t)gcol[base + i] & (GRP_SLOTS - 1)) : 0u;
                            aggs[g].count++;
                            if (ins.aux == AGG_SUM_FMA) {
                                aggs[g].sum_f += vec_rev[i];
                                aggs[g].sum_i += (int64_t)vec_quant[i];
                            } else if (ins.aux == AGG_SUM_I32) {
                                aggs[g].sum_i += (int64_t)db.li_qty[base + i] + vec_case[i] + vec_dot[i];
                            } else if (ins.aux == AGG_MAX_I32) {
                                int32_t val = db.li_qty[base + i] + vec_case[i];
                                if (val > aggs[g].max_i) aggs[g].max_i = val;
                            }
                        }
                        break;
                    }

                    case OP_END:
                        break;
                }
            }
        }
    }

    uint64_t h = XXH64(aggs, GRP_SLOTS * sizeof(AggBucket), 0x53514C56ULL);
    h = XXH64(ht, HT_SIZE * sizeof(HashSlot), h);
    return h;
}

} // namespace sqlvec
