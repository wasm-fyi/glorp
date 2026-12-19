/*
 * Wasm 3.0 Relaxed-SIMD & Tail-Call Kernels for Cray-1 Vector Supercomputer Emulator.
 *
 * Determinism guarantees across V8 and Wasmtime:
 *   1. wasm_f32x4_relaxed_madd: All operands are exact small integers (|s| <= 256,
 *      |a| <= 4096, |b| <= 4,000,000) so |s*a + b| < 2^23 < 2^24. Every product
 *      and sum is exact in IEEE-754 binary32 regardless of FMA fusion.
 *   2. wasm_i32x4_relaxed_laneselect: Lane masks are strictly canonical 0 or -1.
 *   3. wasm_i8x16_relaxed_swizzle: All permutation bytes are strictly in [0..15].
 *   4. __attribute__((musttail)): Tail-call dispatch across Cray-1 vector ops.
 */
#include <stdint.h>
#include <wasm_simd128.h>

enum {
    CRAY_VOP_ADD = 0,
    CRAY_VOP_SUB = 1,
    CRAY_VOP_MADD_FMA = 2,
    CRAY_VOP_MERGE = 3,
    CRAY_VOP_COMPRESS = 4,
    CRAY_VOP_XOR = 5,
    CRAY_VOP_AND = 6,
    CRAY_VOP_SHIFT = 7
};

typedef uint64_t (*CrayVecOpFn)(
    int32_t op_code,
    uint64_t* dst,
    const uint64_t* src_a,
    const uint64_t* src_b,
    uint64_t scalar_or_vm,
    int32_t vl,
    int32_t aux,
    uint64_t* out_aux
);

static uint64_t vop_add(
    int32_t op_code, uint64_t* dst, const uint64_t* src_a, const uint64_t* src_b,
    uint64_t scalar_or_vm, int32_t vl, int32_t aux, uint64_t* out_aux
) {
    (void)op_code; (void)scalar_or_vm; (void)aux;
    int32_t k = 0;
    for (; k + 1 < vl; k += 2) {
        v128_t va = wasm_v128_load(src_a + k);
        v128_t vb = wasm_v128_load(src_b + k);
        wasm_v128_store(dst + k, wasm_i64x2_add(va, vb));
    }
    if (k < vl) {
        dst[k] = src_a[k] + src_b[k];
    }
    if (out_aux) *out_aux = (uint64_t)vl;
    return dst[0];
}

static uint64_t vop_sub(
    int32_t op_code, uint64_t* dst, const uint64_t* src_a, const uint64_t* src_b,
    uint64_t scalar_or_vm, int32_t vl, int32_t aux, uint64_t* out_aux
) {
    (void)op_code; (void)scalar_or_vm; (void)aux;
    int32_t k = 0;
    for (; k + 1 < vl; k += 2) {
        v128_t va = wasm_v128_load(src_a + k);
        v128_t vb = wasm_v128_load(src_b + k);
        wasm_v128_store(dst + k, wasm_i64x2_sub(va, vb));
    }
    if (k < vl) {
        dst[k] = src_a[k] - src_b[k];
    }
    if (out_aux) *out_aux = (uint64_t)vl;
    return dst[0];
}

/*
 * Vector SAXPY / FMA: dst[k] = scalar_s * src_a[k] + src_b[k]
 * Uses wasm_f32x4_relaxed_madd for exact small integers; falls back to
 * exact 64-bit integer arithmetic if any lane exceeds safe f32 integer bounds.
 */
static uint64_t vop_madd_fma(
    int32_t op_code, uint64_t* dst, const uint64_t* src_a, const uint64_t* src_b,
    uint64_t scalar_or_vm, int32_t vl, int32_t aux, uint64_t* out_aux
) {
    (void)op_code; (void)aux;
    int64_t s64 = (int64_t)scalar_or_vm;
    if (s64 >= -256 && s64 <= 256) {
        v128_t vs = wasm_f32x4_splat((float)(int32_t)s64);
        int32_t k = 0;
        for (; k + 3 < vl; k += 4) {
            int64_t a0 = (int64_t)src_a[k + 0], a1 = (int64_t)src_a[k + 1];
            int64_t a2 = (int64_t)src_a[k + 2], a3 = (int64_t)src_a[k + 3];
            int64_t b0 = (int64_t)src_b[k + 0], b1 = (int64_t)src_b[k + 1];
            int64_t b2 = (int64_t)src_b[k + 2], b3 = (int64_t)src_b[k + 3];
            if ((a0 >= -4096 && a0 <= 4096) && (a1 >= -4096 && a1 <= 4096) &&
                (a2 >= -4096 && a2 <= 4096) && (a3 >= -4096 && a3 <= 4096) &&
                (b0 >= -4000000 && b0 <= 4000000) && (b1 >= -4000000 && b1 <= 4000000) &&
                (b2 >= -4000000 && b2 <= 4000000) && (b3 >= -4000000 && b3 <= 4000000)) {
                v128_t va = wasm_f32x4_make((float)(int32_t)a0, (float)(int32_t)a1,
                                            (float)(int32_t)a2, (float)(int32_t)a3);
                v128_t vb = wasm_f32x4_make((float)(int32_t)b0, (float)(int32_t)b1,
                                            (float)(int32_t)b2, (float)(int32_t)b3);
                v128_t vr = wasm_f32x4_relaxed_madd(vs, va, vb);
                v128_t vi = wasm_i32x4_trunc_sat_f32x4(vr);
                dst[k + 0] = (uint64_t)(int64_t)wasm_i32x4_extract_lane(vi, 0);
                dst[k + 1] = (uint64_t)(int64_t)wasm_i32x4_extract_lane(vi, 1);
                dst[k + 2] = (uint64_t)(int64_t)wasm_i32x4_extract_lane(vi, 2);
                dst[k + 3] = (uint64_t)(int64_t)wasm_i32x4_extract_lane(vi, 3);
            } else {
                dst[k + 0] = (uint64_t)(s64 * a0 + b0);
                dst[k + 1] = (uint64_t)(s64 * a1 + b1);
                dst[k + 2] = (uint64_t)(s64 * a2 + b2);
                dst[k + 3] = (uint64_t)(s64 * a3 + b3);
            }
        }
        for (; k < vl; k++) {
            int64_t ak = (int64_t)src_a[k];
            int64_t bk = (int64_t)src_b[k];
            if (ak >= -4096 && ak <= 4096 && bk >= -4000000 && bk <= 4000000) {
                v128_t va = wasm_f32x4_splat((float)(int32_t)ak);
                v128_t vb = wasm_f32x4_splat((float)(int32_t)bk);
                v128_t vr = wasm_f32x4_relaxed_madd(vs, va, vb);
                v128_t vi = wasm_i32x4_trunc_sat_f32x4(vr);
                dst[k] = (uint64_t)(int64_t)wasm_i32x4_extract_lane(vi, 0);
            } else {
                dst[k] = (uint64_t)(s64 * ak + bk);
            }
        }
    } else {
        for (int32_t k = 0; k < vl; k++) {
            dst[k] = (uint64_t)(s64 * (int64_t)src_a[k] + (int64_t)src_b[k]);
        }
    }
    if (out_aux) *out_aux = (uint64_t)vl;
    return dst[0];
}

/*
 * Cray-1 Vector Mask Merge (CVM): dst[k] = (vm bit k) ? src_a[k] : src_b[k]
 * Uses wasm_i32x4_relaxed_laneselect with canonical 0 / -1 masks.
 */
static uint64_t vop_merge(
    int32_t op_code, uint64_t* dst, const uint64_t* src_a, const uint64_t* src_b,
    uint64_t scalar_or_vm, int32_t vl, int32_t aux, uint64_t* out_aux
) {
    (void)op_code; (void)aux;
    uint64_t vm = scalar_or_vm;
    int32_t k = 0;
    for (; k + 1 < vl; k += 2) {
        int32_t m0 = ((vm >> k) & 1ULL) ? -1 : 0;
        int32_t m1 = ((vm >> (k + 1)) & 1ULL) ? -1 : 0;
        v128_t mask = wasm_i32x4_make(m0, m0, m1, m1);
        v128_t va = wasm_v128_load(src_a + k);
        v128_t vb = wasm_v128_load(src_b + k);
        v128_t vr = wasm_i32x4_relaxed_laneselect(va, vb, mask);
        wasm_v128_store(dst + k, vr);
    }
    if (k < vl) {
        int32_t m0 = ((vm >> k) & 1ULL) ? -1 : 0;
        v128_t mask = wasm_i32x4_make(m0, m0, 0, 0);
        v128_t va = wasm_i64x2_make((int64_t)src_a[k], 0);
        v128_t vb = wasm_i64x2_make((int64_t)src_b[k], 0);
        v128_t vr = wasm_i32x4_relaxed_laneselect(va, vb, mask);
        dst[k] = (uint64_t)wasm_i64x2_extract_lane(vr, 0);
    }
    if (out_aux) *out_aux = (uint64_t)vl;
    return dst[0];
}

/*
 * Cray-1 Vector Mask Compress (CM): packs active elements of src_a where
 * (vm >> k) & 1 == 1 contiguously into dst[0..out_cnt-1], zeroing the rest.
 * Uses wasm_i8x16_relaxed_swizzle with indices strictly in [0..15].
 */
static const uint8_t kCompressPerm2x64[4][16] = {
    { 0, 1, 2, 3, 4, 5, 6, 7,   8, 9,10,11,12,13,14,15 }, /* 00: 0 active */
    { 0, 1, 2, 3, 4, 5, 6, 7,   0, 1, 2, 3, 4, 5, 6, 7 }, /* 01: lane 0 active */
    { 8, 9,10,11,12,13,14,15,   8, 9,10,11,12,13,14,15 }, /* 10: lane 1 active */
    { 0, 1, 2, 3, 4, 5, 6, 7,   8, 9,10,11,12,13,14,15 }  /* 11: both active */
};

static uint64_t vop_compress(
    int32_t op_code, uint64_t* dst, const uint64_t* src_a, const uint64_t* src_b,
    uint64_t scalar_or_vm, int32_t vl, int32_t aux, uint64_t* out_aux
) {
    (void)op_code; (void)src_b; (void)aux;
    uint64_t vm = scalar_or_vm;
    uint64_t tmp[64];
    int32_t out_cnt = 0;

    for (int32_t k = 0; k < vl; k += 2) {
        uint32_t b0 = (uint32_t)((vm >> k) & 1ULL);
        uint32_t b1 = (k + 1 < vl) ? (uint32_t)((vm >> (k + 1)) & 1ULL) : 0U;
        uint32_t m2 = b0 | (b1 << 1);
        if (m2 == 0) continue;

        v128_t v = (k + 1 < vl)
            ? wasm_v128_load(src_a + k)
            : wasm_i64x2_make((int64_t)src_a[k], 0);
        v128_t perm = wasm_v128_load(kCompressPerm2x64[m2]);
        v128_t packed = wasm_i8x16_relaxed_swizzle(v, perm);

        uint64_t l0 = (uint64_t)wasm_i64x2_extract_lane(packed, 0);
        uint64_t l1 = (uint64_t)wasm_i64x2_extract_lane(packed, 1);
        tmp[out_cnt++] = l0;
        if (m2 == 3) {
            tmp[out_cnt++] = l1;
        }
    }

    for (int32_t i = 0; i < out_cnt; i++) {
        dst[i] = tmp[i];
    }
    for (int32_t i = out_cnt; i < 64; i++) {
        dst[i] = 0ULL;
    }
    if (out_aux) *out_aux = (uint64_t)out_cnt;
    return (uint64_t)out_cnt;
}

static uint64_t vop_xor(
    int32_t op_code, uint64_t* dst, const uint64_t* src_a, const uint64_t* src_b,
    uint64_t scalar_or_vm, int32_t vl, int32_t aux, uint64_t* out_aux
) {
    (void)op_code; (void)scalar_or_vm; (void)aux;
    int32_t k = 0;
    for (; k + 1 < vl; k += 2) {
        v128_t va = wasm_v128_load(src_a + k);
        v128_t vb = wasm_v128_load(src_b + k);
        wasm_v128_store(dst + k, wasm_v128_xor(va, vb));
    }
    if (k < vl) {
        dst[k] = src_a[k] ^ src_b[k];
    }
    if (out_aux) *out_aux = (uint64_t)vl;
    return dst[0];
}

static uint64_t vop_and(
    int32_t op_code, uint64_t* dst, const uint64_t* src_a, const uint64_t* src_b,
    uint64_t scalar_or_vm, int32_t vl, int32_t aux, uint64_t* out_aux
) {
    (void)op_code; (void)scalar_or_vm; (void)aux;
    int32_t k = 0;
    for (; k + 1 < vl; k += 2) {
        v128_t va = wasm_v128_load(src_a + k);
        v128_t vb = wasm_v128_load(src_b + k);
        wasm_v128_store(dst + k, wasm_v128_and(va, vb));
    }
    if (k < vl) {
        dst[k] = src_a[k] & src_b[k];
    }
    if (out_aux) *out_aux = (uint64_t)vl;
    return dst[0];
}

static uint64_t vop_shift(
    int32_t op_code, uint64_t* dst, const uint64_t* src_a, const uint64_t* src_b,
    uint64_t scalar_or_vm, int32_t vl, int32_t aux, uint64_t* out_aux
) {
    (void)op_code; (void)src_b;
    uint32_t sh = (uint32_t)(scalar_or_vm & 63ULL);
    int32_t dir_right = (aux != 0);
    int32_t k = 0;
    for (; k + 1 < vl; k += 2) {
        v128_t va = wasm_v128_load(src_a + k);
        v128_t vr = dir_right ? wasm_u64x2_shr(va, sh) : wasm_i64x2_shl(va, sh);
        wasm_v128_store(dst + k, vr);
    }
    if (k < vl) {
        dst[k] = dir_right ? (src_a[k] >> sh) : (src_a[k] << sh);
    }
    if (out_aux) *out_aux = (uint64_t)vl;
    return dst[0];
}

static const CrayVecOpFn kCrayVecOps[8] = {
    vop_add,
    vop_sub,
    vop_madd_fma,
    vop_merge,
    vop_compress,
    vop_xor,
    vop_and,
    vop_shift
};

uint64_t cray_exec_vec_op_tail(
    int32_t op_code,
    uint64_t* dst,
    const uint64_t* src_a,
    const uint64_t* src_b,
    uint64_t scalar_or_vm,
    int32_t vl,
    int32_t aux,
    uint64_t* out_aux
) {
    uint32_t slot = (uint32_t)op_code & 7U;
    CrayVecOpFn fn = kCrayVecOps[slot];
    __attribute__((musttail)) return fn(op_code, dst, src_a, src_b, scalar_or_vm, vl, aux, out_aux);
}
