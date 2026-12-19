#include "tensor_vm.hpp"
#include <wasm_simd128.h>
#include <math.h>
#include <string.h>

namespace tinyml_vm {

static inline int32_t clamp_i32(int32_t v, int32_t lo, int32_t hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

static inline int8_t requant_scalar(int32_t acc, int32_t out_zp, float eff_scale, int32_t lo, int32_t hi) {
    float scaled = static_cast<float>(acc) * eff_scale;
    int32_t q = static_cast<int32_t>(__builtin_nearbyintf(scaled)) + out_zp;
    return static_cast<int8_t>(clamp_i32(q, lo, hi));
}

// Dot product of 16-aligned int8 slices with zero-point subtraction via i16x8 extmul + i32x4.dot_i16x8_s
static inline int32_t dot_i8_simd(const int8_t* a, const int8_t* b, int32_t len, int32_t a_zp, int32_t b_zp) {
    v128_t acc = wasm_i32x4_const(0, 0, 0, 0);
    v128_t vazp = wasm_i16x8_splat(static_cast<int16_t>(a_zp));
    v128_t vbzp = wasm_i16x8_splat(static_cast<int16_t>(b_zp));

    int32_t i = 0;
    for (; i + 16 <= len; i += 16) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);

        // Widen to i16x8 and subtract zero-points
        v128_t va_lo = wasm_i16x8_sub(wasm_i16x8_extend_low_i8x16(va), vazp);
        v128_t va_hi = wasm_i16x8_sub(wasm_i16x8_extend_high_i8x16(va), vazp);
        v128_t vb_lo = wasm_i16x8_sub(wasm_i16x8_extend_low_i8x16(vb), vbzp);
        v128_t vb_hi = wasm_i16x8_sub(wasm_i16x8_extend_high_i8x16(vb), vbzp);

        acc = wasm_i32x4_add(acc, wasm_i32x4_dot_i16x8(va_lo, vb_lo));
        acc = wasm_i32x4_add(acc, wasm_i32x4_dot_i16x8(va_hi, vb_hi));
    }

    int32_t sum = wasm_i32x4_extract_lane(acc, 0) +
                  wasm_i32x4_extract_lane(acc, 1) +
                  wasm_i32x4_extract_lane(acc, 2) +
                  wasm_i32x4_extract_lane(acc, 3);

    for (; i < len; ++i) {
        sum += (static_cast<int32_t>(a[i]) - a_zp) * (static_cast<int32_t>(b[i]) - b_zp);
    }
    return sum;
}

// Requantizes 4 int32 accumulators using f32x4.nearest + i32x4.trunc_sat_f32x4 + clamp
static inline void requant_4_to_i8(
    const int32_t* acc4, int8_t* out4,
    int32_t out_zp, float eff_scale, int32_t lo, int32_t hi
) {
    v128_t vacc = wasm_v128_load(acc4);
    v128_t fval = wasm_f32x4_mul(wasm_f32x4_convert_i32x4(vacc), wasm_f32x4_splat(eff_scale));
    v128_t q32  = wasm_i32x4_add(wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_nearest(fval)), wasm_i32x4_splat(out_zp));
    q32 = wasm_i32x4_min(wasm_i32x4_max(q32, wasm_i32x4_splat(lo)), wasm_i32x4_splat(hi));
    v128_t q16  = wasm_i16x8_narrow_i32x4(q32, q32);
    v128_t q8   = wasm_i8x16_narrow_i16x8(q16, q16);
    uint32_t packed = static_cast<uint32_t>(wasm_i32x4_extract_lane(q8, 0));
    memcpy(out4, &packed, 4);
}

void matmul_int8_simd(TensorVM& vm, const TensorInst& inst) {
    const TensorDesc& A = vm.tensors[inst.src0];
    const TensorDesc& B = vm.tensors[inst.src1]; // stored transposed as [N, K] for contiguous dot products
    TensorDesc& D = vm.tensors[inst.dst];

    const int32_t M = A.n * A.h * A.w;
    const int32_t K = A.c;
    const int32_t N = B.n; // weights layout [N, K]
    const int8_t* a_ptr = vm.ptr(inst.src0);
    const int8_t* b_ptr = vm.ptr(inst.src1);
    int8_t* d_ptr = vm.ptr(inst.dst);
    const int32_t* bias = (inst.bias_off != 0xFFFFu) ? (vm.bias_arena + inst.bias_off) : nullptr;

    const float eff_scale = (A.scale * B.scale) / D.scale;
    const int32_t lo = inst.fuse_relu6 ? D.zero_pt : -128;
    const int32_t hi = inst.fuse_relu6 ? D.q6_limit : 127;

    for (int32_t m = 0; m < M; ++m) {
        const int8_t* a_row = a_ptr + m * K;
        int8_t* d_row = d_ptr + m * N;

        int32_t n = 0;
        for (; n + 4 <= N; n += 4) {
            alignas(16) int32_t acc4[4];
            for (int32_t k = 0; k < 4; ++k) {
                int32_t dot = dot_i8_simd(a_row, b_ptr + (n + k) * K, K, A.zero_pt, B.zero_pt);
                if (bias) dot += bias[n + k];
                acc4[k] = dot;
            }
            requant_4_to_i8(acc4, d_row + n, D.zero_pt, eff_scale, lo, hi);
        }
        for (; n < N; ++n) {
            int32_t dot = dot_i8_simd(a_row, b_ptr + n * K, K, A.zero_pt, B.zero_pt);
            if (bias) dot += bias[n];
            d_row[n] = requant_scalar(dot, D.zero_pt, eff_scale, lo, hi);
        }
    }
    vm.mac_ops += static_cast<uint64_t>(M) * K * N;
}

void matmul_int8_scalar(
    const int8_t* a, const int8_t* b, const int32_t* bias, int8_t* out,
    int32_t M, int32_t K, int32_t N,
    int32_t a_zp, int32_t b_zp, int32_t out_zp,
    float eff_scale, int32_t clamp_lo, int32_t clamp_hi
) {
    for (int32_t m = 0; m < M; ++m) {
        for (int32_t n = 0; n < N; ++n) {
            int32_t acc = bias ? bias[n] : 0;
            for (int32_t k = 0; k < K; ++k) {
                acc += (static_cast<int32_t>(a[m * K + k]) - a_zp) *
                       (static_cast<int32_t>(b[n * K + k]) - b_zp);
            }
            out[m * N + n] = requant_scalar(acc, out_zp, eff_scale, clamp_lo, clamp_hi);
        }
    }
}

void conv2d_int8_simd(TensorVM& vm, const TensorInst& inst) {
    const TensorDesc& X = vm.tensors[inst.src0]; // [N, H, W, Cin]
    const TensorDesc& W = vm.tensors[inst.src1]; // [Cout, Kh, Kw, Cin]
    TensorDesc& D = vm.tensors[inst.dst];

    const int8_t* x_ptr = vm.ptr(inst.src0);
    const int8_t* w_ptr = vm.ptr(inst.src1);
    int8_t* d_ptr = vm.ptr(inst.dst);
    const int32_t* bias = (inst.bias_off != 0xFFFFu) ? (vm.bias_arena + inst.bias_off) : nullptr;

    const int32_t Kh = W.h, Kw = W.w, Cin = X.c, Cout = D.c;
    const int32_t pad = inst.pad, stride = inst.stride;
    const float eff_scale = (X.scale * W.scale) / D.scale;
    const int32_t lo = inst.fuse_relu6 ? D.zero_pt : -128;
    const int32_t hi = inst.fuse_relu6 ? D.q6_limit : 127;

    for (int32_t oy = 0; oy < D.h; ++oy) {
        for (int32_t ox = 0; ox < D.w; ++ox) {
            int8_t* out_px = d_ptr + (oy * D.w + ox) * Cout;
            int32_t oc = 0;
            for (; oc + 4 <= Cout; oc += 4) {
                alignas(16) int32_t acc4[4];
                for (int32_t k = 0; k < 4; ++k) {
                    acc4[k] = bias ? bias[oc + k] : 0;
                }
                for (int32_t ky = 0; ky < Kh; ++ky) {
                    int32_t iy = oy * stride + ky - pad;
                    if (iy < 0 || iy >= X.h) continue;
                    for (int32_t kx = 0; kx < Kw; ++kx) {
                        int32_t ix = ox * stride + kx - pad;
                        if (ix < 0 || ix >= X.w) continue;
                        const int8_t* x_px = x_ptr + (iy * X.w + ix) * Cin;
                        for (int32_t k = 0; k < 4; ++k) {
                            const int8_t* w_sub = w_ptr + (((oc + k) * Kh + ky) * Kw + kx) * Cin;
                            acc4[k] += dot_i8_simd(x_px, w_sub, Cin, X.zero_pt, W.zero_pt);
                        }
                    }
                }
                requant_4_to_i8(acc4, out_px + oc, D.zero_pt, eff_scale, lo, hi);
            }
            for (; oc < Cout; ++oc) {
                int32_t acc = bias ? bias[oc] : 0;
                for (int32_t ky = 0; ky < Kh; ++ky) {
                    int32_t iy = oy * stride + ky - pad;
                    if (iy < 0 || iy >= X.h) continue;
                    for (int32_t kx = 0; kx < Kw; ++kx) {
                        int32_t ix = ox * stride + kx - pad;
                        if (ix < 0 || ix >= X.w) continue;
                        const int8_t* x_px = x_ptr + (iy * X.w + ix) * Cin;
                        const int8_t* w_sub = w_ptr + ((oc * Kh + ky) * Kw + kx) * Cin;
                        acc += dot_i8_simd(x_px, w_sub, Cin, X.zero_pt, W.zero_pt);
                    }
                }
                out_px[oc] = requant_scalar(acc, D.zero_pt, eff_scale, lo, hi);
            }
        }
    }
    vm.mac_ops += static_cast<uint64_t>(D.h) * D.w * Cout * Kh * Kw * Cin;
}

void dwconv2d_int8_simd(TensorVM& vm, const TensorInst& inst) {
    const TensorDesc& X = vm.tensors[inst.src0];
    const TensorDesc& W = vm.tensors[inst.src1]; // [1, Kh, Kw, C]
    TensorDesc& D = vm.tensors[inst.dst];

    const int8_t* x_ptr = vm.ptr(inst.src0);
    const int8_t* w_ptr = vm.ptr(inst.src1);
    int8_t* d_ptr = vm.ptr(inst.dst);
    const int32_t* bias = (inst.bias_off != 0xFFFFu) ? (vm.bias_arena + inst.bias_off) : nullptr;

    const int32_t Kh = W.h, Kw = W.w, C = X.c;
    const int32_t pad = inst.pad, stride = inst.stride;
    const float eff_scale = (X.scale * W.scale) / D.scale;
    const int32_t lo = inst.fuse_relu6 ? D.zero_pt : -128;
    const int32_t hi = inst.fuse_relu6 ? D.q6_limit : 127;

    const v128_t vxzp = wasm_i16x8_splat(static_cast<int16_t>(X.zero_pt));
    const v128_t vwzp = wasm_i16x8_splat(static_cast<int16_t>(W.zero_pt));

    for (int32_t oy = 0; oy < D.h; ++oy) {
        for (int32_t ox = 0; ox < D.w; ++ox) {
            int8_t* out_px = d_ptr + (oy * D.w + ox) * C;
            int32_t c = 0;
            // Process 16 channels at a time using i16x8_extmul + i32x4
            for (; c + 16 <= C; c += 16) {
                v128_t acc0 = bias ? wasm_v128_load(bias + c + 0) : wasm_i32x4_const(0, 0, 0, 0);
                v128_t acc1 = bias ? wasm_v128_load(bias + c + 4) : wasm_i32x4_const(0, 0, 0, 0);
                v128_t acc2 = bias ? wasm_v128_load(bias + c + 8) : wasm_i32x4_const(0, 0, 0, 0);
                v128_t acc3 = bias ? wasm_v128_load(bias + c + 12) : wasm_i32x4_const(0, 0, 0, 0);

                for (int32_t ky = 0; ky < Kh; ++ky) {
                    int32_t iy = oy * stride + ky - pad;
                    if (iy < 0 || iy >= X.h) continue;
                    for (int32_t kx = 0; kx < Kw; ++kx) {
                        int32_t ix = ox * stride + kx - pad;
                        if (ix < 0 || ix >= X.w) continue;
                        v128_t vx = wasm_v128_load(x_ptr + (iy * X.w + ix) * C + c);
                        v128_t vw = wasm_v128_load(w_ptr + (ky * Kw + kx) * C + c);

                        v128_t x_lo = wasm_i16x8_sub(wasm_i16x8_extend_low_i8x16(vx), vxzp);
                        v128_t x_hi = wasm_i16x8_sub(wasm_i16x8_extend_high_i8x16(vx), vxzp);
                        v128_t w_lo = wasm_i16x8_sub(wasm_i16x8_extend_low_i8x16(vw), vwzp);
                        v128_t w_hi = wasm_i16x8_sub(wasm_i16x8_extend_high_i8x16(vw), vwzp);

                        v128_t p0 = wasm_i32x4_extmul_low_i16x8(x_lo, w_lo);
                        v128_t p1 = wasm_i32x4_extmul_high_i16x8(x_lo, w_lo);
                        v128_t p2 = wasm_i32x4_extmul_low_i16x8(x_hi, w_hi);
                        v128_t p3 = wasm_i32x4_extmul_high_i16x8(x_hi, w_hi);

                        acc0 = wasm_i32x4_add(acc0, p0);
                        acc1 = wasm_i32x4_add(acc1, p1);
                        acc2 = wasm_i32x4_add(acc2, p2);
                        acc3 = wasm_i32x4_add(acc3, p3);
                    }
                }
                alignas(16) int32_t tmp[16];
                wasm_v128_store(tmp + 0, acc0);
                wasm_v128_store(tmp + 4, acc1);
                wasm_v128_store(tmp + 8, acc2);
                wasm_v128_store(tmp + 12, acc3);
                requant_4_to_i8(tmp + 0, out_px + c + 0, D.zero_pt, eff_scale, lo, hi);
                requant_4_to_i8(tmp + 4, out_px + c + 4, D.zero_pt, eff_scale, lo, hi);
                requant_4_to_i8(tmp + 8, out_px + c + 8, D.zero_pt, eff_scale, lo, hi);
                requant_4_to_i8(tmp + 12, out_px + c + 12, D.zero_pt, eff_scale, lo, hi);
            }
            for (; c < C; ++c) {
                int32_t acc = bias ? bias[c] : 0;
                for (int32_t ky = 0; ky < Kh; ++ky) {
                    int32_t iy = oy * stride + ky - pad;
                    if (iy < 0 || iy >= X.h) continue;
                    for (int32_t kx = 0; kx < Kw; ++kx) {
                        int32_t ix = ox * stride + kx - pad;
                        if (ix < 0 || ix >= X.w) continue;
                        acc += (static_cast<int32_t>(x_ptr[(iy * X.w + ix) * C + c]) - X.zero_pt) *
                               (static_cast<int32_t>(w_ptr[(ky * Kw + kx) * C + c]) - W.zero_pt);
                    }
                }
                out_px[c] = requant_scalar(acc, D.zero_pt, eff_scale, lo, hi);
            }
        }
    }
    vm.mac_ops += static_cast<uint64_t>(D.h) * D.w * Kh * Kw * C;
}

void relu6_int8_simd(TensorVM& vm, const TensorInst& inst) {
    const TensorDesc& X = vm.tensors[inst.src0];
    TensorDesc& D = vm.tensors[inst.dst];
    const int8_t* x_ptr = vm.ptr(inst.src0);
    int8_t* d_ptr = vm.ptr(inst.dst);
    const uint32_t n = X.byte_size();

    const int8_t lo = static_cast<int8_t>(clamp_i32(D.zero_pt, -128, 127));
    const int8_t hi = static_cast<int8_t>(clamp_i32(D.q6_limit, -128, 127));
    v128_t vlo = wasm_i8x16_splat(lo);
    v128_t vhi = wasm_i8x16_splat(hi);

    uint32_t i = 0;
    for (; i + 16 <= n; i += 16) {
        v128_t v = wasm_v128_load(x_ptr + i);
        v = wasm_i8x16_min(wasm_i8x16_max(v, vlo), vhi);
        wasm_v128_store(d_ptr + i, v);
    }
    for (; i < n; ++i) {
        d_ptr[i] = static_cast<int8_t>(clamp_i32(x_ptr[i], lo, hi));
    }
}

void add_int8_simd(TensorVM& vm, const TensorInst& inst) {
    const TensorDesc& A = vm.tensors[inst.src0];
    const TensorDesc& B = vm.tensors[inst.src1];
    TensorDesc& D = vm.tensors[inst.dst];
    const int8_t* a_ptr = vm.ptr(inst.src0);
    const int8_t* b_ptr = vm.ptr(inst.src1);
    int8_t* d_ptr = vm.ptr(inst.dst);
    const uint32_t n = A.byte_size();

    const float sa = A.scale / D.scale;
    const float sb = B.scale / D.scale;
    const v128_t vsa = wasm_f32x4_splat(sa);
    const v128_t vsb = wasm_f32x4_splat(sb);
    const v128_t vazp = wasm_i32x4_splat(A.zero_pt);
    const v128_t vbzp = wasm_i32x4_splat(B.zero_pt);
    const v128_t vdzp = wasm_i32x4_splat(D.zero_pt);
    const int32_t lo = inst.fuse_relu6 ? D.zero_pt : -128;
    const int32_t hi = inst.fuse_relu6 ? D.q6_limit : 127;
    const v128_t vlo = wasm_i32x4_splat(lo);
    const v128_t vhi = wasm_i32x4_splat(hi);

    uint32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t va = wasm_i32x4_sub(wasm_i32x4_extend_low_i16x8(wasm_i16x8_extend_low_i8x16(wasm_v128_load32_zero(a_ptr + i))), vazp);
        v128_t vb = wasm_i32x4_sub(wasm_i32x4_extend_low_i16x8(wasm_i16x8_extend_low_i8x16(wasm_v128_load32_zero(b_ptr + i))), vbzp);
        v128_t fa = wasm_f32x4_mul(wasm_f32x4_convert_i32x4(va), vsa);
        v128_t fb = wasm_f32x4_mul(wasm_f32x4_convert_i32x4(vb), vsb);
        v128_t q  = wasm_i32x4_add(wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_nearest(wasm_f32x4_add(fa, fb))), vdzp);
        q = wasm_i32x4_min(wasm_i32x4_max(q, vlo), vhi);
        v128_t q16 = wasm_i16x8_narrow_i32x4(q, q);
        v128_t q8  = wasm_i8x16_narrow_i16x8(q16, q16);
        uint32_t packed = static_cast<uint32_t>(wasm_i32x4_extract_lane(q8, 0));
        memcpy(d_ptr + i, &packed, 4);
    }
    for (; i < n; ++i) {
        float val = (static_cast<float>(a_ptr[i] - A.zero_pt) * sa) +
                    (static_cast<float>(b_ptr[i] - B.zero_pt) * sb);
        int32_t q = static_cast<int32_t>(__builtin_nearbyintf(val)) + D.zero_pt;
        d_ptr[i] = static_cast<int8_t>(clamp_i32(q, lo, hi));
    }
}

void avgpool_int8_simd(TensorVM& vm, const TensorInst& inst) {
    const TensorDesc& X = vm.tensors[inst.src0];
    TensorDesc& D = vm.tensors[inst.dst];
    const int8_t* x_ptr = vm.ptr(inst.src0);
    int8_t* d_ptr = vm.ptr(inst.dst);
    const int32_t C = X.c;
    const float inv = (X.scale / D.scale) / static_cast<float>(X.h * X.w);

    int32_t c = 0;
    for (; c + 4 <= C; c += 4) {
        alignas(16) int32_t sum4[4] = {0, 0, 0, 0};
        for (int32_t y = 0; y < X.h; ++y) {
            for (int32_t x = 0; x < X.w; ++x) {
                const int8_t* p = x_ptr + (y * X.w + x) * C + c;
                for (int32_t k = 0; k < 4; ++k) {
                    sum4[k] += static_cast<int32_t>(p[k]) - X.zero_pt;
                }
            }
        }
        requant_4_to_i8(sum4, d_ptr + c, D.zero_pt, inv, -128, 127);
    }
    for (; c < C; ++c) {
        int32_t sum = 0;
        for (int32_t y = 0; y < X.h; ++y) {
            for (int32_t x = 0; x < X.w; ++x) {
                sum += static_cast<int32_t>(x_ptr[(y * X.w + x) * C + c]) - X.zero_pt;
            }
        }
        d_ptr[c] = requant_scalar(sum, D.zero_pt, inv, -128, 127);
    }
}

void softmax_int8_simd(TensorVM& vm, const TensorInst& inst) {
    const TensorDesc& X = vm.tensors[inst.src0];
    TensorDesc& D = vm.tensors[inst.dst];
    const int8_t* x_ptr = vm.ptr(inst.src0);
    int8_t* d_ptr = vm.ptr(inst.dst);
    const int32_t n = static_cast<int32_t>(X.byte_size());

    int8_t max_q = x_ptr[0];
    for (int32_t i = 1; i < n; ++i) {
        if (x_ptr[i] > max_q) max_q = x_ptr[i];
    }
    float probs[64];
    float sum = 0.0f;
    for (int32_t i = 0; i < n; ++i) {
        float diff = static_cast<float>(x_ptr[i] - max_q) * X.scale;
        float e = expf(diff);
        probs[i] = e;
        sum += e;
    }
    float inv_sum = 1.0f / (sum * D.scale);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vp = wasm_f32x4_mul(wasm_v128_load(probs + i), wasm_f32x4_splat(inv_sum));
        v128_t q32 = wasm_i32x4_add(wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_nearest(vp)), wasm_i32x4_splat(D.zero_pt));
        q32 = wasm_i32x4_min(wasm_i32x4_max(q32, wasm_i32x4_splat(-128)), wasm_i32x4_splat(127));
        v128_t q16 = wasm_i16x8_narrow_i32x4(q32, q32);
        v128_t q8 = wasm_i8x16_narrow_i16x8(q16, q16);
        uint32_t packed = static_cast<uint32_t>(wasm_i32x4_extract_lane(q8, 0));
        memcpy(d_ptr + i, &packed, 4);
    }
    for (; i < n; ++i) {
        int32_t q = static_cast<int32_t>(__builtin_nearbyintf(probs[i] * inv_sum)) + D.zero_pt;
        d_ptr[i] = static_cast<int8_t>(clamp_i32(q, -128, 127));
    }
}

void TensorVM::init() {
    arena = static_cast<int8_t*>(glorp_malloc(ARENA_BYTES));
    bias_arena = static_cast<int32_t*>(glorp_malloc(BIAS_WORDS * sizeof(int32_t)));
    num_tensors = 0;
    arena_used = 0;
    bias_used = 0;
    mac_ops = 0;
}

uint8_t TensorVM::alloc_tensor(int32_t n, int32_t h, int32_t w, int32_t c, float scale, int32_t zp) {
    uint32_t aligned = (arena_used + 15u) & ~15u;
    uint32_t bytes = static_cast<uint32_t>(n * h * w * c);
    uint8_t tid = static_cast<uint8_t>(num_tensors++);
    int32_t q6 = static_cast<int32_t>(__builtin_nearbyintf(6.0f / scale)) + zp;
    if (q6 > 127) q6 = 127;
    tensors[tid] = TensorDesc{n, h, w, c, aligned, zp, scale, q6};
    arena_used = aligned + bytes;
    return tid;
}

uint16_t TensorVM::alloc_bias(int32_t count) {
    uint32_t aligned = (bias_used + 3u) & ~3u;
    uint16_t off = static_cast<uint16_t>(aligned);
    bias_used = aligned + static_cast<uint32_t>(count);
    return off;
}

void TensorVM::run(const TensorInst* prog, uint32_t len) {
    for (uint32_t pc = 0; pc < len; ++pc) {
        const TensorInst& inst = prog[pc];
        switch (inst.op) {
        case TensorOp::CONV2D_INT8:   conv2d_int8_simd(*this, inst); break;
        case TensorOp::DWCONV2D_INT8: dwconv2d_int8_simd(*this, inst); break;
        case TensorOp::MATMUL_INT8:   matmul_int8_simd(*this, inst); break;
        case TensorOp::ADD_INT8:      add_int8_simd(*this, inst); break;
        case TensorOp::RELU6_INT8:    relu6_int8_simd(*this, inst); break;
        case TensorOp::AVGPOOL_INT8:  avgpool_int8_simd(*this, inst); break;
        case TensorOp::SOFTMAX_INT8:  softmax_int8_simd(*this, inst); break;
        case TensorOp::HALT:          return;
        }
    }
}

} // namespace tinyml_vm
