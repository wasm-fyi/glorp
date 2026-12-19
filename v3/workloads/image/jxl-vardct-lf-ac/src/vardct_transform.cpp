#include "vardct_transform.hpp"

namespace jxl {

namespace {

void build_dct_matrix(int N, float* fwd, float* inv) {
    const double pi_over_n = M_PI / static_cast<double>(N);
    const double s0 = sqrt(1.0 / static_cast<double>(N));
    const double sk = sqrt(2.0 / static_cast<double>(N));
    for (int k = 0; k < N; ++k) {
        double scale = (k == 0) ? s0 : sk;
        for (int n = 0; n < N; ++n) {
            float v = static_cast<float>(scale * cos(pi_over_n * (static_cast<double>(n) + 0.5) * static_cast<double>(k)));
            fwd[k * N + n] = v;
            inv[n * N + k] = v;
        }
    }
}

const float* get_fwd_table(const DctTables& tbl, int N) {
    if (N == 8) return tbl.fwd8;
    if (N == 16) return tbl.fwd16;
    return tbl.fwd32;
}

const float* get_inv_table(const DctTables& tbl, int N) {
    if (N == 8) return tbl.inv8;
    if (N == 16) return tbl.inv16;
    return tbl.inv32;
}

// Vectorized 1D transform: out[k] = sum_{n=0}^{N-1} mat[k*N + n] * in[n]
// Processes 4 outputs or 4 inputs in parallel using Wasm 3.0 Relaxed SIMD FMA.
static inline void transform_1d_rows(const float* mat, int N, const float* in, int in_stride,
                                     float* out, int rows) {
    for (int r = 0; r < rows; ++r) {
        const float* src = in + r * in_stride;
        float* dst = out + r * N;
        for (int k = 0; k < N; ++k) {
            const float* mrow = mat + k * N;
            v128_t acc = wasm_f32x4_splat(0.0f);
            for (int n = 0; n < N; n += 4) {
                v128_t va = wasm_v128_load(mrow + n);
                v128_t vb = wasm_v128_load(src + n);
                acc = wasm_f32x4_relaxed_madd(va, vb, acc);
            }
            float tmp[4];
            wasm_v128_store(tmp, acc);
            dst[k] = (tmp[0] + tmp[1]) + (tmp[2] + tmp[3]);
        }
    }
}

// Column transform: out[k * cols + c] = sum_{n=0}^{H-1} mat[k * H + n] * in[n * cols + c]
// Vectorizes 4 columns at a time with Wasm 3.0 Relaxed SIMD FMA.
static inline void transform_1d_cols(const float* mat, int H, const float* in,
                                     float* out, int out_stride, int cols) {
    for (int k = 0; k < H; ++k) {
        const float* mrow = mat + k * H;
        float* dst = out + k * out_stride;
        for (int c = 0; c < cols; c += 4) {
            v128_t acc = wasm_f32x4_splat(0.0f);
            for (int n = 0; n < H; ++n) {
                v128_t vm = wasm_f32x4_splat(mrow[n]);
                v128_t vx = wasm_v128_load(in + n * cols + c);
                acc = wasm_f32x4_relaxed_madd(vm, vx, acc);
            }
            wasm_v128_store(dst + c, acc);
        }
    }
}

} // namespace

void DctTables::init() {
    build_dct_matrix(8, fwd8, inv8);
    build_dct_matrix(16, fwd16, inv16);
    build_dct_matrix(32, fwd32, inv32);
}

void forward_dct_2d(const DctTables& tbl, const float* src, int src_stride,
                    float* coeffs_out, int w, int h) {
    alignas(16) float tmp[32 * 32];
    const float* m_row = get_fwd_table(tbl, w);
    const float* m_col = get_fwd_table(tbl, h);
    transform_1d_rows(m_row, w, src, src_stride, tmp, h);
    transform_1d_cols(m_col, h, tmp, coeffs_out, w, w);
}

void inverse_dct_2d(const DctTables& tbl, const float* coeffs_in,
                    float* dst, int dst_stride, int w, int h) {
    alignas(16) float tmp[32 * 32];
    const float* m_row = get_inv_table(tbl, w);
    const float* m_col = get_inv_table(tbl, h);
    transform_1d_rows(m_row, w, coeffs_in, w, tmp, h);
    transform_1d_cols(m_col, h, tmp, dst, dst_stride, w);
}

void forward_vardct_image(const DctTables& tbl, const Image3F& xyb_in,
                          const AcStrategyGrid& grid,
                          Image3F& coeff_planes, Image3F& lf_planes) {
    alignas(16) float block_coeff[32 * 32];

    for (int by = 0; by < grid.by; ++by) {
        for (int bx = 0; bx < grid.bx; ++bx) {
            int gidx = by * grid.bx + bx;
            if (!grid.is_anchor[gidx]) continue;

            StrategyInfo info = strategy_info(grid.type[gidx]);
            int x0 = bx * 8;
            int y0 = by * 8;
            // LF normalization factor matching libjxl DC/LF scale
            float lf_scale = 1.0f / sqrtf(static_cast<float>(info.px_w * info.px_h));

            for (int c = 0; c < 3; ++c) {
                const float* src = xyb_in.c[c].row(y0) + x0;
                forward_dct_2d(tbl, src, xyb_in.width, block_coeff, info.px_w, info.px_h);

                // Extract LF sub-block (top-left lf_w x lf_h) into global 1/8-scale LF plane
                for (int ly = 0; ly < info.lf_h; ++ly) {
                    for (int lx = 0; lx < info.lf_w; ++lx) {
                        lf_planes.c[c].at(bx + lx, by + ly) = block_coeff[ly * info.px_w + lx] * lf_scale;
                        block_coeff[ly * info.px_w + lx] = 0.0f; // zero LF from AC buffer
                    }
                }

                // Store AC coefficients into coeff_planes region
                for (int dy = 0; dy < info.px_h; ++dy) {
                    float* dst = coeff_planes.c[c].row(y0 + dy) + x0;
                    memcpy(dst, block_coeff + dy * info.px_w, static_cast<size_t>(info.px_w) * sizeof(float));
                }
            }
        }
    }
}

void inverse_vardct_image(const DctTables& tbl, const Image3F& coeff_planes,
                          const Image3F& lf_planes, const AcStrategyGrid& grid,
                          Image3F& xyb_out) {
    alignas(16) float block_coeff[32 * 32];

    for (int by = 0; by < grid.by; ++by) {
        for (int bx = 0; bx < grid.bx; ++bx) {
            int gidx = by * grid.bx + bx;
            if (!grid.is_anchor[gidx]) continue;

            StrategyInfo info = strategy_info(grid.type[gidx]);
            int x0 = bx * 8;
            int y0 = by * 8;
            float inv_lf_scale = sqrtf(static_cast<float>(info.px_w * info.px_h));

            for (int c = 0; c < 3; ++c) {
                for (int dy = 0; dy < info.px_h; ++dy) {
                    const float* src = coeff_planes.c[c].row(y0 + dy) + x0;
                    memcpy(block_coeff + dy * info.px_w, src, static_cast<size_t>(info.px_w) * sizeof(float));
                }

                // Re-insert decoded LF sub-block
                for (int ly = 0; ly < info.lf_h; ++ly) {
                    for (int lx = 0; lx < info.lf_w; ++lx) {
                        block_coeff[ly * info.px_w + lx] = lf_planes.c[c].at(bx + lx, by + ly) * inv_lf_scale;
                    }
                }

                float* dst = xyb_out.c[c].row(y0) + x0;
                inverse_dct_2d(tbl, block_coeff, dst, xyb_out.width, info.px_w, info.px_h);
            }
        }
    }
}

uint64_t encode_decode_lf_planes(Image3F& lf_planes, float distance) {
    // JPEG XL LF quantization & Clamped-Gradient predictor (modular LF channel)
    const float lf_qstep[3] = {
        0.0022f * distance,
        0.0065f * distance,
        0.0110f * distance,
    };

    const int w = lf_planes.width;
    const int h = lf_planes.height;
    uint64_t hash = glorp_fnv1a64_init();

    int32_t* qbuf = static_cast<int32_t*>(glorp_malloc(static_cast<size_t>(w) * static_cast<size_t>(h) * sizeof(int32_t)));

    for (int c = 0; c < 3; ++c) {
        const float inv_step = 1.0f / lf_qstep[c];
        const float step = lf_qstep[c];

        for (int y = 0; y < h; ++y) {
            for (int x = 0; x < w; ++x) {
                float v = lf_planes.c[c].at(x, y) * inv_step;
                int32_t q = static_cast<int32_t>(v >= 0.0f ? (v + 0.5f) : (v - 0.5f));
                qbuf[y * w + x] = q;

                // Clamped-gradient predictor (N + W - NW clamped to [min(N,W), max(N,W)])
                int32_t pred = 0;
                if (x > 0 && y > 0) {
                    int32_t N = qbuf[(y - 1) * w + x];
                    int32_t W = qbuf[y * w + (x - 1)];
                    int32_t NW = qbuf[(y - 1) * w + (x - 1)];
                    int32_t grad = N + W - NW;
                    int32_t lo = N < W ? N : W;
                    int32_t hi = N > W ? N : W;
                    pred = grad < lo ? lo : (grad > hi ? hi : grad);
                } else if (x > 0) {
                    pred = qbuf[y * w + (x - 1)];
                } else if (y > 0) {
                    pred = qbuf[(y - 1) * w + x];
                }

                int32_t resid = q - pred;
                hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(static_cast<uint32_t>(resid)));

                // Reconstruct dequantized LF value
                lf_planes.c[c].at(x, y) = static_cast<float>(q) * step;
            }
        }
    }

    glorp_free(qbuf);
    return hash;
}

} // namespace jxl
