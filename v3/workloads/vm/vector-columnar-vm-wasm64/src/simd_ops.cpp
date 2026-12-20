#include "vector.hpp"
#include <wasm_simd128.h>

namespace colvm {

void ColumnTable::alloc(uint32_t rows, uint32_t cols, const DType* types) {
    num_rows = rows;
    num_cols = cols;
    for (uint32_t c = 0; c < cols; ++c) {
        col_types[c] = types[c];
        if (types[c] == DType::FLOAT32) {
            col_f32[c] = static_cast<float*>(glorp_malloc(rows * sizeof(float)));
            col_i32[c] = nullptr;
        } else {
            col_i32[c] = static_cast<int32_t*>(glorp_malloc(rows * sizeof(int32_t)));
            col_f32[c] = nullptr;
        }
    }
}

void ColumnTable::read_chunk(uint32_t row_offset, DataChunk& out) const {
    uint32_t rem = (row_offset < num_rows) ? (num_rows - row_offset) : 0;
    uint16_t n = static_cast<uint16_t>(rem > VECTOR_SIZE ? VECTOR_SIZE : rem);
    out.reset(num_cols);
    out.count = n;
    for (uint32_t c = 0; c < num_cols; ++c) {
        out.cols[c].init(col_types[c]);
        if (col_types[c] == DType::FLOAT32) {
            memcpy(out.cols[c].f32, col_f32[c] + row_offset, n * sizeof(float));
        } else {
            memcpy(out.cols[c].i32, col_i32[c] + row_offset, n * sizeof(int32_t));
        }
    }
}

void filter_i32_simd(
    const ColumnVector& vec, CmpOp op, int32_t arg0, int32_t arg1,
    SelectionVector& sel, bool use_existing_sel
) {
    const v128_t va0 = wasm_i32x4_splat(arg0);
    const v128_t va1 = wasm_i32x4_splat(arg1);

    auto eval_4 = [&](v128_t vx) -> uint32_t {
        v128_t m;
        switch (op) {
        case CmpOp::EQ:      m = wasm_i32x4_eq(vx, va0); break;
        case CmpOp::GT:      m = wasm_i32x4_gt(vx, va0); break;
        case CmpOp::GE:      m = wasm_i32x4_ge(vx, va0); break;
        case CmpOp::LT:      m = wasm_i32x4_lt(vx, va0); break;
        case CmpOp::LE:      m = wasm_i32x4_le(vx, va0); break;
        case CmpOp::BETWEEN: m = wasm_v128_and(wasm_i32x4_ge(vx, va0), wasm_i32x4_le(vx, va1)); break;
        }
        return static_cast<uint32_t>(wasm_i32x4_bitmask(m));
    };

    if (!use_existing_sel) {
        uint16_t n = sel.count;
        uint16_t out_n = 0;
        uint16_t i = 0;
        for (; i + 4 <= n; i += 4) {
            v128_t vx = wasm_v128_load(vec.i32 + i);
            uint32_t mask = eval_4(vx);
            while (mask != 0) {
                uint32_t lane = static_cast<uint32_t>(__builtin_ctz(mask));
                uint16_t r = static_cast<uint16_t>(i + lane);
                if (vec.is_valid(r)) {
                    sel.idx[out_n++] = r;
                }
                mask &= mask - 1u;
            }
        }
        for (; i < n; ++i) {
            if (!vec.is_valid(i)) continue;
            int32_t v = vec.i32[i];
            bool ok = false;
            switch (op) {
            case CmpOp::EQ:      ok = v == arg0; break;
            case CmpOp::GT:      ok = v > arg0; break;
            case CmpOp::GE:      ok = v >= arg0; break;
            case CmpOp::LT:      ok = v < arg0; break;
            case CmpOp::LE:      ok = v <= arg0; break;
            case CmpOp::BETWEEN: ok = v >= arg0 && v <= arg1; break;
            }
            if (ok) sel.idx[out_n++] = i;
        }
        sel.count = out_n;
    } else {
        uint16_t n = sel.count;
        uint16_t out_n = 0;
        uint16_t i = 0;
        for (; i + 4 <= n; i += 4) {
            uint16_t r0 = sel.idx[i + 0];
            uint16_t r1 = sel.idx[i + 1];
            uint16_t r2 = sel.idx[i + 2];
            uint16_t r3 = sel.idx[i + 3];
            v128_t vx = wasm_i32x4_make(vec.i32[r0], vec.i32[r1], vec.i32[r2], vec.i32[r3]);
            uint32_t mask = eval_4(vx);
            while (mask != 0) {
                uint32_t lane = static_cast<uint32_t>(__builtin_ctz(mask));
                uint16_t r = sel.idx[i + lane];
                if (vec.is_valid(r)) {
                    sel.idx[out_n++] = r;
                }
                mask &= mask - 1u;
            }
        }
        for (; i < n; ++i) {
            uint16_t r = sel.idx[i];
            if (!vec.is_valid(r)) continue;
            int32_t v = vec.i32[r];
            bool ok = false;
            switch (op) {
            case CmpOp::EQ:      ok = v == arg0; break;
            case CmpOp::GT:      ok = v > arg0; break;
            case CmpOp::GE:      ok = v >= arg0; break;
            case CmpOp::LT:      ok = v < arg0; break;
            case CmpOp::LE:      ok = v <= arg0; break;
            case CmpOp::BETWEEN: ok = v >= arg0 && v <= arg1; break;
            }
            if (ok) sel.idx[out_n++] = r;
        }
        sel.count = out_n;
    }
}

void filter_f32_simd(
    const ColumnVector& vec, CmpOp op, float arg0, float arg1,
    SelectionVector& sel, bool use_existing_sel
) {
    const v128_t va0 = wasm_f32x4_splat(arg0);
    const v128_t va1 = wasm_f32x4_splat(arg1);

    auto eval_4 = [&](v128_t vx) -> uint32_t {
        v128_t m;
        switch (op) {
        case CmpOp::EQ:      m = wasm_f32x4_eq(vx, va0); break;
        case CmpOp::GT:      m = wasm_f32x4_gt(vx, va0); break;
        case CmpOp::GE:      m = wasm_f32x4_ge(vx, va0); break;
        case CmpOp::LT:      m = wasm_f32x4_lt(vx, va0); break;
        case CmpOp::LE:      m = wasm_f32x4_le(vx, va0); break;
        case CmpOp::BETWEEN: m = wasm_v128_and(wasm_f32x4_ge(vx, va0), wasm_f32x4_le(vx, va1)); break;
        }
        return static_cast<uint32_t>(wasm_i32x4_bitmask(m));
    };

    uint16_t n = sel.count;
    uint16_t out_n = 0;
    uint16_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vx;
        if (use_existing_sel) {
            vx = wasm_f32x4_make(
                vec.f32[sel.idx[i + 0]], vec.f32[sel.idx[i + 1]],
                vec.f32[sel.idx[i + 2]], vec.f32[sel.idx[i + 3]]
            );
        } else {
            vx = wasm_v128_load(vec.f32 + i);
        }
        uint32_t mask = eval_4(vx);
        while (mask != 0) {
            uint32_t lane = static_cast<uint32_t>(__builtin_ctz(mask));
            uint16_t r = use_existing_sel ? sel.idx[i + lane] : static_cast<uint16_t>(i + lane);
            if (vec.is_valid(r)) sel.idx[out_n++] = r;
            mask &= mask - 1u;
        }
    }
    for (; i < n; ++i) {
        uint16_t r = use_existing_sel ? sel.idx[i] : i;
        if (!vec.is_valid(r)) continue;
        float v = vec.f32[r];
        bool ok = false;
        switch (op) {
        case CmpOp::EQ:      ok = v == arg0; break;
        case CmpOp::GT:      ok = v > arg0; break;
        case CmpOp::GE:      ok = v >= arg0; break;
        case CmpOp::LT:      ok = v < arg0; break;
        case CmpOp::LE:      ok = v <= arg0; break;
        case CmpOp::BETWEEN: ok = v >= arg0 && v <= arg1; break;
        }
        if (ok) sel.idx[out_n++] = r;
    }
    sel.count = out_n;
}

void project_disc_revenue_simd(
    const ColumnVector& price, const ColumnVector& disc, const ColumnVector& tax,
    ColumnVector& out_disc_price, ColumnVector& out_charge,
    const SelectionVector* sel, uint16_t count
) {
    out_disc_price.init(DType::FLOAT32);
    out_charge.init(DType::FLOAT32);
    const v128_t vone = wasm_f32x4_splat(1.0f);

    if (!sel) {
        uint16_t i = 0;
        for (; i + 4 <= count; i += 4) {
            v128_t vp = wasm_v128_load(price.f32 + i);
            v128_t vd = wasm_v128_load(disc.f32 + i);
            v128_t vt = wasm_v128_load(tax.f32 + i);
            v128_t dp = wasm_f32x4_mul(vp, wasm_f32x4_sub(vone, vd));
            v128_t ch = wasm_f32x4_mul(dp, wasm_f32x4_add(vone, vt));
            wasm_v128_store(out_disc_price.f32 + i, dp);
            wasm_v128_store(out_charge.f32 + i, ch);
        }
        for (; i < count; ++i) {
            float dp = price.f32[i] * (1.0f - disc.f32[i]);
            out_disc_price.f32[i] = dp;
            out_charge.f32[i] = dp * (1.0f + tax.f32[i]);
        }
    } else {
        uint16_t n = sel->count;
        uint16_t i = 0;
        for (; i + 4 <= n; i += 4) {
            uint16_t r0 = sel->idx[i + 0], r1 = sel->idx[i + 1];
            uint16_t r2 = sel->idx[i + 2], r3 = sel->idx[i + 3];
            v128_t vp = wasm_f32x4_make(price.f32[r0], price.f32[r1], price.f32[r2], price.f32[r3]);
            v128_t vd = wasm_f32x4_make(disc.f32[r0], disc.f32[r1], disc.f32[r2], disc.f32[r3]);
            v128_t vt = wasm_f32x4_make(tax.f32[r0], tax.f32[r1], tax.f32[r2], tax.f32[r3]);
            v128_t dp = wasm_f32x4_mul(vp, wasm_f32x4_sub(vone, vd));
            v128_t ch = wasm_f32x4_mul(dp, wasm_f32x4_add(vone, vt));
            out_disc_price.f32[r0] = wasm_f32x4_extract_lane(dp, 0);
            out_disc_price.f32[r1] = wasm_f32x4_extract_lane(dp, 1);
            out_disc_price.f32[r2] = wasm_f32x4_extract_lane(dp, 2);
            out_disc_price.f32[r3] = wasm_f32x4_extract_lane(dp, 3);
            out_charge.f32[r0] = wasm_f32x4_extract_lane(ch, 0);
            out_charge.f32[r1] = wasm_f32x4_extract_lane(ch, 1);
            out_charge.f32[r2] = wasm_f32x4_extract_lane(ch, 2);
            out_charge.f32[r3] = wasm_f32x4_extract_lane(ch, 3);
        }
        for (; i < n; ++i) {
            uint16_t r = sel->idx[i];
            float dp = price.f32[r] * (1.0f - disc.f32[r]);
            out_disc_price.f32[r] = dp;
            out_charge.f32[r] = dp * (1.0f + tax.f32[r]);
        }
    }
}

void project_linear_i32_simd(
    const ColumnVector& a, const ColumnVector& b, int32_t mul_a, int32_t mul_b, int32_t bias,
    ColumnVector& out, uint16_t count
) {
    out.init(DType::INT32);
    const v128_t vma = wasm_i32x4_splat(mul_a);
    const v128_t vmb = wasm_i32x4_splat(mul_b);
    const v128_t vb  = wasm_i32x4_splat(bias);
    uint16_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t va = wasm_v128_load(a.i32 + i);
        v128_t vbc = wasm_v128_load(b.i32 + i);
        v128_t res = wasm_i32x4_add(
            wasm_i32x4_add(wasm_i32x4_mul(va, vma), wasm_i32x4_mul(vbc, vmb)),
            vb
        );
        wasm_v128_store(out.i32 + i, res);
    }
    for (; i < count; ++i) {
        out.i32[i] = a.i32[i] * mul_a + b.i32[i] * mul_b + bias;
    }
}

void flatten_chunk(DataChunk& chunk) {
    if (!chunk.has_sel) return;
    uint16_t n = chunk.sel.count;
    for (uint32_t c = 0; c < chunk.num_cols; ++c) {
        ColumnVector& col = chunk.cols[c];
        if (col.dtype == DType::FLOAT32) {
            for (uint16_t i = 0; i < n; ++i) {
                col.f32[i] = col.f32[chunk.sel.idx[i]];
            }
        } else {
            for (uint16_t i = 0; i < n; ++i) {
                col.i32[i] = col.i32[chunk.sel.idx[i]];
            }
        }
    }
    chunk.count = n;
    chunk.has_sel = false;
}

void hash_i32_simd(const int32_t* keys, uint32_t* out_hashes, uint16_t count) {
    const v128_t c1 = wasm_i32x4_splat(static_cast<int32_t>(0x85ebca6bu));
    const v128_t c2 = wasm_i32x4_splat(static_cast<int32_t>(0xc2b2ae35u));
    uint16_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t k = wasm_v128_load(keys + i);
        k = wasm_v128_xor(k, wasm_u32x4_shr(k, 16));
        k = wasm_i32x4_mul(k, c1);
        k = wasm_v128_xor(k, wasm_u32x4_shr(k, 13));
        k = wasm_i32x4_mul(k, c2);
        k = wasm_v128_xor(k, wasm_u32x4_shr(k, 16));
        wasm_v128_store(out_hashes + i, k);
    }
    for (; i < count; ++i) {
        uint32_t k = static_cast<uint32_t>(keys[i]);
        k ^= k >> 16;
        k *= 0x85ebca6bu;
        k ^= k >> 13;
        k *= 0xc2b2ae35u;
        k ^= k >> 16;
        out_hashes[i] = k;
    }
}

void agg_global_chunk_simd(
    const DataChunk& chunk, uint32_t qty_col, uint32_t price_col,
    uint32_t dprice_col, uint32_t charge_col, GlobalAggResult& acc
) {
    const ColumnVector& v_qty = chunk.cols[qty_col];
    const ColumnVector& v_prc = chunk.cols[price_col];
    const ColumnVector& v_dpr = chunk.cols[dprice_col];
    const ColumnVector& v_chg = chunk.cols[charge_col];

    const uint16_t n = chunk.has_sel ? chunk.sel.count : chunk.count;
    if (n == 0) return;

    if (!chunk.has_sel) {
        v128_t v_min = wasm_i32x4_splat(acc.min_qty);
        v128_t v_max = wasm_i32x4_splat(acc.max_qty);
        v128_t v_sum_qty = wasm_i64x2_const(0, 0);
        uint16_t i = 0;
        for (; i + 4 <= n; i += 4) {
            v128_t q = wasm_v128_load(v_qty.i32 + i);
            v_min = wasm_i32x4_min(v_min, q);
            v_max = wasm_i32x4_max(v_max, q);
            v_sum_qty = wasm_i64x2_add(v_sum_qty, wasm_i64x2_extend_low_i32x4(q));
            v_sum_qty = wasm_i64x2_add(v_sum_qty, wasm_i64x2_extend_high_i32x4(q));
        }
        acc.sum_qty += wasm_i64x2_extract_lane(v_sum_qty, 0) + wasm_i64x2_extract_lane(v_sum_qty, 1);
        for (int l = 0; l < 4; ++l) {
            int32_t mn = (l == 0) ? wasm_i32x4_extract_lane(v_min, 0)
                       : (l == 1) ? wasm_i32x4_extract_lane(v_min, 1)
                       : (l == 2) ? wasm_i32x4_extract_lane(v_min, 2)
                                  : wasm_i32x4_extract_lane(v_min, 3);
            int32_t mx = (l == 0) ? wasm_i32x4_extract_lane(v_max, 0)
                       : (l == 1) ? wasm_i32x4_extract_lane(v_max, 1)
                       : (l == 2) ? wasm_i32x4_extract_lane(v_max, 2)
                                  : wasm_i32x4_extract_lane(v_max, 3);
            if (mn < acc.min_qty) acc.min_qty = mn;
            if (mx > acc.max_qty) acc.max_qty = mx;
        }
        for (; i < n; ++i) {
            int32_t q = v_qty.i32[i];
            acc.sum_qty += q;
            if (q < acc.min_qty) acc.min_qty = q;
            if (q > acc.max_qty) acc.max_qty = q;
        }
        for (uint16_t j = 0; j < n; ++j) {
            acc.sum_base_price += static_cast<double>(v_prc.f32[j]);
            acc.sum_disc_price += static_cast<double>(v_dpr.f32[j]);
            acc.sum_charge += static_cast<double>(v_chg.f32[j]);
        }
    } else {
        for (uint16_t i = 0; i < n; ++i) {
            uint16_t r = chunk.sel.idx[i];
            int32_t q = v_qty.i32[r];
            acc.sum_qty += q;
            if (q < acc.min_qty) acc.min_qty = q;
            if (q > acc.max_qty) acc.max_qty = q;
            acc.sum_base_price += static_cast<double>(v_prc.f32[r]);
            acc.sum_disc_price += static_cast<double>(v_dpr.f32[r]);
            acc.sum_charge += static_cast<double>(v_chg.f32[r]);
        }
    }
    acc.count += n;
}

} // namespace colvm
