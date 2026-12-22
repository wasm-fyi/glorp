#include "bc7_simd.hpp"
#include <wasm_simd128.h>

namespace bc7 {

uint32_t block_ssd_relaxed(const uint8_t* orig64, const uint8_t* dec64) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    for (int i = 0; i < 64; i += 4) {
        v128_t a = wasm_f32x4_make(
            static_cast<float>(orig64[i + 0]), static_cast<float>(orig64[i + 1]),
            static_cast<float>(orig64[i + 2]), static_cast<float>(orig64[i + 3]));
        v128_t b = wasm_f32x4_make(
            static_cast<float>(dec64[i + 0]), static_cast<float>(dec64[i + 1]),
            static_cast<float>(dec64[i + 2]), static_cast<float>(dec64[i + 3]));
        v128_t d = wasm_f32x4_sub(a, b);
        acc = wasm_f32x4_relaxed_madd(d, d, acc);
    }
    float total = wasm_f32x4_extract_lane(acc, 0) +
                  wasm_f32x4_extract_lane(acc, 1) +
                  wasm_f32x4_extract_lane(acc, 2) +
                  wasm_f32x4_extract_lane(acc, 3);
    return static_cast<uint32_t>(total);
}

uint32_t subset_ssd_relaxed(const uint8_t* orig64, const uint8_t* dec64,
                            const uint8_t* part16, uint8_t subset_id, bool use_alpha) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    for (int p = 0; p < 16; p++) {
        if (part16[p] != subset_id) continue;
        const int i = p * 4;
        v128_t a = wasm_f32x4_make(
            static_cast<float>(orig64[i + 0]),
            static_cast<float>(orig64[i + 1]),
            static_cast<float>(orig64[i + 2]),
            use_alpha ? static_cast<float>(orig64[i + 3]) : 0.0f);
        v128_t b = wasm_f32x4_make(
            static_cast<float>(dec64[i + 0]),
            static_cast<float>(dec64[i + 1]),
            static_cast<float>(dec64[i + 2]),
            use_alpha ? static_cast<float>(dec64[i + 3]) : 0.0f);
        v128_t d = wasm_f32x4_sub(a, b);
        acc = wasm_f32x4_relaxed_madd(d, d, acc);
    }
    float total = wasm_f32x4_extract_lane(acc, 0) +
                  wasm_f32x4_extract_lane(acc, 1) +
                  wasm_f32x4_extract_lane(acc, 2) +
                  wasm_f32x4_extract_lane(acc, 3);
    return static_cast<uint32_t>(total);
}

void rotate_block_relaxed(const uint8_t* src64, uint8_t* dst64, int32_t rot) {
    v128_t perm;
    if (rot == 1) {
        perm = wasm_i8x16_const(3, 1, 2, 0,  7, 5, 6, 4,  11, 9, 10, 8,  15, 13, 14, 12);
    } else if (rot == 2) {
        perm = wasm_i8x16_const(0, 3, 2, 1,  4, 7, 6, 5,  8, 11, 10, 9,  12, 15, 14, 13);
    } else if (rot == 3) {
        perm = wasm_i8x16_const(0, 1, 3, 2,  4, 5, 7, 6,  8, 9, 11, 10,  12, 13, 15, 14);
    } else {
        perm = wasm_i8x16_const(0, 1, 2, 3,  4, 5, 6, 7,  8, 9, 10, 11,  12, 13, 14, 15);
    }
    for (int off = 0; off < 64; off += 16) {
        v128_t v = wasm_v128_load(src64 + off);
        v128_t r = wasm_i8x16_relaxed_swizzle(v, perm);
        wasm_v128_store(dst64 + off, r);
    }
}

SubsetFit fit_subset_pca_relaxed(const uint8_t* orig64, const uint8_t* part16,
                                 uint8_t subset_id, bool use_alpha) {
    SubsetFit fit{};
    int32_t sum[4] = {0, 0, 0, 0};
    int32_t bmin[4] = {255, 255, 255, 255};
    int32_t bmax[4] = {0, 0, 0, 0};
    int32_t count = 0;

    for (int p = 0; p < 16; p++) {
        if (part16[p] != subset_id) continue;
        count++;
        const uint8_t* px = orig64 + p * 4;
        for (int c = 0; c < 4; c++) {
            int32_t v = (c == 3 && !use_alpha) ? 255 : static_cast<int32_t>(px[c]);
            sum[c] += v;
            if (v < bmin[c]) bmin[c] = v;
            if (v > bmax[c]) bmax[c] = v;
        }
    }

    if (count == 0) {
        for (int c = 0; c < 4; c++) {
            fit.min_rgba[c] = 0;
            fit.max_rgba[c] = 0;
            fit.axis_q8[c] = 0;
        }
        return fit;
    }

    int32_t mean[4];
    for (int c = 0; c < 4; c++) {
        mean[c] = (sum[c] + (count >> 1)) / count;
    }

    // Build centered pixel deltas in [-64..63] for the quantized covariance.
    int8_t d0[16] = {0};
    int8_t d1[16] = {0};
    int8_t d2[16] = {0};
    int8_t d3[16] = {0};
    int32_t centered[16][4];
    for (int p = 0; p < 16; p++) {
        if (part16[p] != subset_id) {
            centered[p][0] = centered[p][1] = centered[p][2] = centered[p][3] = 0;
            continue;
        }
        const uint8_t* px = orig64 + p * 4;
        for (int c = 0; c < 4; c++) {
            int32_t v = (c == 3 && !use_alpha) ? 255 : static_cast<int32_t>(px[c]);
            centered[p][c] = v - mean[c];
        }
        // Scale by 1/4 into [-63..63] for signed 7-bit dot product input
        int32_t q0 = centered[p][0] >> 2;
        int32_t q1 = centered[p][1] >> 2;
        int32_t q2 = centered[p][2] >> 2;
        int32_t q3 = centered[p][3] >> 2;
        if (q0 < -63) q0 = -63; if (q0 > 63) q0 = 63;
        if (q1 < -63) q1 = -63; if (q1 > 63) q1 = 63;
        if (q2 < -63) q2 = -63; if (q2 > 63) q2 = 63;
        if (q3 < -63) q3 = -63; if (q3 > 63) q3 = 63;
        d0[p] = static_cast<int8_t>(q0);
        d1[p] = static_cast<int8_t>(q1);
        d2[p] = static_cast<int8_t>(q2);
        d3[p] = static_cast<int8_t>(q3);
    }

    // Compute 4x4 covariance matrix upper triangle using i32x4.relaxed_dot_i8x16_i7x16_add
    v128_t vd0 = wasm_v128_load(d0);
    v128_t vd1 = wasm_v128_load(d1);
    v128_t vd2 = wasm_v128_load(d2);
    v128_t vd3 = wasm_v128_load(d3);
    v128_t zero = wasm_i32x4_splat(0);

    auto hsum_dot = [&](v128_t a, v128_t b) -> int32_t {
        // The second relaxed dot operand must have its high bit clear.
        const auto low = wasm_v128_and(b, wasm_i8x16_splat(127));
        const auto sign = wasm_u8x16_shr(b, 7);
        const auto unsigned_dot = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(a, low, zero);
        const auto sign_dot = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(a, sign, zero);
        const auto p = wasm_i32x4_sub(unsigned_dot, wasm_i32x4_shl(sign_dot, 7));
        return wasm_i32x4_extract_lane(p, 0) + wasm_i32x4_extract_lane(p, 1) +
               wasm_i32x4_extract_lane(p, 2) + wasm_i32x4_extract_lane(p, 3);
    };

    int32_t cov[4][4];
    v128_t vecs[4] = {vd0, vd1, vd2, vd3};
    int chans = use_alpha ? 4 : 3;
    for (int i = 0; i < 4; i++) {
        for (int j = 0; j < 4; j++) cov[i][j] = 0;
    }
    for (int i = 0; i < chans; i++) {
        for (int j = i; j < chans; j++) {
            int32_t cval = hsum_dot(vecs[i], vecs[j]);
            cov[i][j] = cval;
            cov[j][i] = cval;
        }
    }

    // Initial principal axis from diagonal span / dominant channel
    int32_t axis[4] = {
        bmax[0] - bmin[0],
        bmax[1] - bmin[1],
        bmax[2] - bmin[2],
        use_alpha ? (bmax[3] - bmin[3]) : 0
    };
    if (axis[0] == 0 && axis[1] == 0 && axis[2] == 0 && axis[3] == 0) {
        for (int c = 0; c < 4; c++) {
            fit.min_rgba[c] = static_cast<uint8_t>(bmin[c]);
            fit.max_rgba[c] = static_cast<uint8_t>(bmax[c]);
            fit.axis_q8[c] = 0;
        }
        return fit;
    }

    // 4 integer power iterations on covariance matrix (normalized to Q8)
    for (int iter = 0; iter < 4; iter++) {
        int64_t next_ax[4] = {0, 0, 0, 0};
        for (int i = 0; i < chans; i++) {
            int64_t acc = 0;
            for (int j = 0; j < chans; j++) {
                acc += static_cast<int64_t>(cov[i][j]) * static_cast<int64_t>(axis[j]);
            }
            next_ax[i] = acc;
        }
        int64_t max_abs = 1;
        for (int i = 0; i < chans; i++) {
            int64_t av = next_ax[i] < 0 ? -next_ax[i] : next_ax[i];
            if (av > max_abs) max_abs = av;
        }
        for (int i = 0; i < chans; i++) {
            axis[i] = static_cast<int32_t>((next_ax[i] * 256) / max_abs);
        }
    }

    // Project centered pixels onto principal axis to tighten endpoints along PCA line
    int64_t norm2 = 0;
    for (int c = 0; c < chans; c++) {
        norm2 += static_cast<int64_t>(axis[c]) * static_cast<int64_t>(axis[c]);
    }
    if (norm2 == 0) norm2 = 1;

    int64_t min_t = 0x7FFFFFFFLL;
    int64_t max_t = -0x7FFFFFFFLL;
    for (int p = 0; p < 16; p++) {
        if (part16[p] != subset_id) continue;
        int64_t dot = 0;
        for (int c = 0; c < chans; c++) {
            dot += static_cast<int64_t>(centered[p][c]) * static_cast<int64_t>(axis[c]);
        }
        if (dot < min_t) min_t = dot;
        if (dot > max_t) max_t = dot;
    }

    for (int c = 0; c < 4; c++) {
        if (c >= chans) {
            fit.min_rgba[c] = 255;
            fit.max_rgba[c] = 255;
            fit.axis_q8[c] = 0;
            continue;
        }
        int32_t lo = mean[c] + static_cast<int32_t>((min_t * axis[c]) / norm2);
        int32_t hi = mean[c] + static_cast<int32_t>((max_t * axis[c]) / norm2);
        if (lo < 0) lo = 0; if (lo > 255) lo = 255;
        if (hi < 0) hi = 0; if (hi > 255) hi = 255;
        fit.min_rgba[c] = static_cast<uint8_t>(lo);
        fit.max_rgba[c] = static_cast<uint8_t>(hi);
        fit.axis_q8[c] = axis[c];
    }
    return fit;
}

uint32_t quantize_subset_relaxed(const uint8_t* orig64, const uint8_t* part16,
                                 uint8_t subset_id, const uint8_t* pal_rgba,
                                 int32_t num_levels, bool use_alpha,
                                 uint8_t* out_idx16) {
    v128_t pal_r[4], pal_g[4], pal_b[4], pal_a[4];
    const int groups = num_levels >> 2;
    for (int g = 0; g < groups; g++) {
        const uint8_t* p = pal_rgba + (g * 16);
        pal_r[g] = wasm_f32x4_make(static_cast<float>(p[0]), static_cast<float>(p[4]),
                                   static_cast<float>(p[8]), static_cast<float>(p[12]));
        pal_g[g] = wasm_f32x4_make(static_cast<float>(p[1]), static_cast<float>(p[5]),
                                   static_cast<float>(p[9]), static_cast<float>(p[13]));
        pal_b[g] = wasm_f32x4_make(static_cast<float>(p[2]), static_cast<float>(p[6]),
                                   static_cast<float>(p[10]), static_cast<float>(p[14]));
        pal_a[g] = wasm_f32x4_make(static_cast<float>(p[3]), static_cast<float>(p[7]),
                                   static_cast<float>(p[11]), static_cast<float>(p[15]));
    }

    uint32_t total_err = 0;
    const v128_t lane_offsets = wasm_i32x4_const(0, 1, 2, 3);

    for (int p = 0; p < 16; p++) {
        if (part16[p] != subset_id) continue;
        const uint8_t* px = orig64 + p * 4;
        v128_t pr = wasm_f32x4_splat(static_cast<float>(px[0]));
        v128_t pg = wasm_f32x4_splat(static_cast<float>(px[1]));
        v128_t pb = wasm_f32x4_splat(static_cast<float>(px[2]));
        v128_t pa = wasm_f32x4_splat(static_cast<float>(px[3]));

        v128_t best_err = wasm_i32x4_splat(0x7FFFFFFF);
        v128_t best_idx = wasm_i32x4_splat(0);

        for (int g = 0; g < groups; g++) {
            v128_t dr = wasm_f32x4_sub(pr, pal_r[g]);
            v128_t dg = wasm_f32x4_sub(pg, pal_g[g]);
            v128_t db = wasm_f32x4_sub(pb, pal_b[g]);

            v128_t err_f = wasm_f32x4_mul(dr, dr);
            err_f = wasm_f32x4_relaxed_madd(dg, dg, err_f);
            err_f = wasm_f32x4_relaxed_madd(db, db, err_f);
            if (use_alpha) {
                v128_t da = wasm_f32x4_sub(pa, pal_a[g]);
                err_f = wasm_f32x4_relaxed_madd(da, da, err_f);
            }
            v128_t err_i = wasm_i32x4_trunc_sat_f32x4(err_f);
            v128_t cand_idx = wasm_i32x4_add(wasm_i32x4_splat(g * 4), lane_offsets);
            v128_t lt = wasm_i32x4_lt(err_i, best_err);
            best_err = wasm_i32x4_relaxed_laneselect(err_i, best_err, lt);
            best_idx = wasm_i32x4_relaxed_laneselect(cand_idx, best_idx, lt);
        }

        int32_t errs[4] = {
            wasm_i32x4_extract_lane(best_err, 0),
            wasm_i32x4_extract_lane(best_err, 1),
            wasm_i32x4_extract_lane(best_err, 2),
            wasm_i32x4_extract_lane(best_err, 3),
        };
        int32_t idxs[4] = {
            wasm_i32x4_extract_lane(best_idx, 0),
            wasm_i32x4_extract_lane(best_idx, 1),
            wasm_i32x4_extract_lane(best_idx, 2),
            wasm_i32x4_extract_lane(best_idx, 3),
        };
        int32_t min_e = errs[0];
        int32_t min_i = idxs[0];
        for (int k = 1; k < 4; k++) {
            if (errs[k] < min_e) {
                min_e = errs[k];
                min_i = idxs[k];
            }
        }
        out_idx16[p] = static_cast<uint8_t>(min_i);
        total_err += static_cast<uint32_t>(min_e);
    }
    return total_err;
}

} // namespace bc7
