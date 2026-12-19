#include "cfl_quant_entropy.hpp"

namespace jxl {

namespace {

// JXL Chroma-from-Luma quantization factor (1/84 per step, matching libjxl kColorFactor)
constexpr float kColorFactor = 84.0f;
constexpr float kBaseX = 0.0f;
constexpr float kBaseB = 1.0f;

static inline uint32_t pack_signed(int32_t v) {
    return v >= 0 ? static_cast<uint32_t>(v) * 2u : static_cast<uint32_t>(-v) * 2u - 1u;
}

// Hybrid-uint token encoding (0..15 direct, >=16 split into MSB+mantissa token + extra bits)
static inline uint32_t hybrid_uint_token(uint32_t val, uint32_t& extra_bits) {
    if (val < 16u) {
        extra_bits = 0u;
        return val;
    }
    uint32_t nbits = 31u - static_cast<uint32_t>(__builtin_clz(val));
    uint32_t top_bit = (val >> (nbits - 1u)) & 1u;
    extra_bits = nbits - 1u;
    uint32_t tok = 16u + (nbits - 4u) * 2u + top_bit;
    return tok < 64u ? tok : 63u;
}

// Frequency-dependent psychovisual quantization weight for (u, v) in (w, h) block
static inline float psychovisual_qweight(int u, int v, int w, int h, int channel) {
    float fu = static_cast<float>(u) / static_cast<float>(w);
    float fv = static_cast<float>(v) / static_cast<float>(h);
    float r2 = fu * fu + fv * fv;
    // Higher frequencies quantized progressively more aggressively (CSF rolloff)
    // Diagonal frequencies (u*v) receive additional oblique effect weighting
    float diag = (fu * fv) * 1.45f;
    float ch_base = (channel == 0) ? 0.014f : ((channel == 1) ? 0.022f : 0.042f);
    return ch_base * (1.0f + 5.8f * r2 + 3.2f * diag);
}

} // namespace

void estimate_cfl_map(const Image3F& coeff_planes, CflMap& cfl) {
    for (int ty = 0; ty < kColorTilesY; ++ty) {
        for (int tx = 0; tx < kColorTilesX; ++tx) {
            int y0 = ty * kColorTileDim;
            int x0 = tx * kColorTileDim;

            v128_t v_yy = wasm_f32x4_splat(0.0f);
            v128_t v_yx = wasm_f32x4_splat(0.0f);
            v128_t v_yb = wasm_f32x4_splat(0.0f);

            for (int y = y0; y < y0 + kColorTileDim; ++y) {
                const float* rx = coeff_planes.c[0].row(y) + x0;
                const float* ry = coeff_planes.c[1].row(y) + x0;
                const float* rb = coeff_planes.c[2].row(y) + x0;

                for (int x = 0; x < kColorTileDim; x += 4) {
                    v128_t vx = wasm_v128_load(rx + x);
                    v128_t vy = wasm_v128_load(ry + x);
                    v128_t vb = wasm_v128_load(rb + x);

                    v_yy = wasm_f32x4_relaxed_madd(vy, vy, v_yy);
                    v_yx = wasm_f32x4_relaxed_madd(vy, vx, v_yx);
                    v_yb = wasm_f32x4_relaxed_madd(vy, vb, v_yb);
                }
            }

            float ayy[4], ayx[4], ayb[4];
            wasm_v128_store(ayy, v_yy);
            wasm_v128_store(ayx, v_yx);
            wasm_v128_store(ayb, v_yb);

            float sum_yy = (ayy[0] + ayy[1]) + (ayy[2] + ayy[3]) + 1e-4f;
            float sum_yx = (ayx[0] + ayx[1]) + (ayx[2] + ayx[3]);
            float sum_yb = (ayb[0] + ayb[1]) + (ayb[2] + ayb[3]);

            float ratio_x = sum_yx / sum_yy;
            float ratio_b = sum_yb / sum_yy;

            int qx = clampi(static_cast<int>((ratio_x - kBaseX) * kColorFactor + (ratio_x >= kBaseX ? 0.5f : -0.5f)), -127, 127);
            int qb = clampi(static_cast<int>((ratio_b - kBaseB) * kColorFactor + (ratio_b >= kBaseB ? 0.5f : -0.5f)), -127, 127);

            int tidx = ty * kColorTilesX + tx;
            cfl.ytox[tidx] = static_cast<int8_t>(qx);
            cfl.ytob[tidx] = static_cast<int8_t>(qb);
            cfl.ytox_f[tidx] = kBaseX + static_cast<float>(qx) * (1.0f / kColorFactor);
            cfl.ytob_f[tidx] = kBaseB + static_cast<float>(qb) * (1.0f / kColorFactor);
        }
    }
}

void apply_cfl_prediction(Image3F& coeff_planes, const CflMap& cfl, bool inverse) {
    const float sign = inverse ? 1.0f : -1.0f;

    for (int ty = 0; ty < kColorTilesY; ++ty) {
        for (int tx = 0; tx < kColorTilesX; ++tx) {
            int tidx = ty * kColorTilesX + tx;
            v128_t vkx = wasm_f32x4_splat(sign * cfl.ytox_f[tidx]);
            v128_t vkb = wasm_f32x4_splat(sign * cfl.ytob_f[tidx]);

            int y0 = ty * kColorTileDim;
            int x0 = tx * kColorTileDim;

            for (int y = y0; y < y0 + kColorTileDim; ++y) {
                float* rx = coeff_planes.c[0].row(y) + x0;
                const float* ry = coeff_planes.c[1].row(y) + x0;
                float* rb = coeff_planes.c[2].row(y) + x0;

                for (int x = 0; x < kColorTileDim; x += 4) {
                    v128_t vx = wasm_v128_load(rx + x);
                    v128_t vy = wasm_v128_load(ry + x);
                    v128_t vb = wasm_v128_load(rb + x);

                    vx = wasm_f32x4_relaxed_madd(vy, vkx, vx);
                    vb = wasm_f32x4_relaxed_madd(vy, vkb, vb);

                    wasm_v128_store(rx + x, vx);
                    wasm_v128_store(rb + x, vb);
                }
            }
        }
    }
}

void quantize_tokenize_dequantize_ac(Image3F& coeff_planes,
                                     const AcStrategyGrid& grid,
                                     const Plane<float>& quant_field,
                                     float distance,
                                     EncodeStats& stats) {
    uint32_t token_hist[256];
    memset(token_hist, 0, sizeof(token_hist));

    uint64_t ac_hash = glorp_fnv1a64_init();
    uint32_t extra_bit_total = 0;

    alignas(16) int32_t qblock[32 * 32];
    alignas(16) float step_buf[32 * 32];

    const v128_t vhalf = wasm_f32x4_splat(0.5f);
    const v128_t vnhalf = wasm_f32x4_splat(-0.5f);
    const v128_t vzero = wasm_f32x4_splat(0.0f);
    const v128_t vdead = wasm_f32x4_splat(0.58f); // psychovisual dead-zone threshold
    const v128_t vcap = wasm_f32x4_splat(16383.0f);
    const v128_t vncap = wasm_f32x4_splat(-16383.0f);
    const v128_t vzero_i = wasm_i32x4_splat(0);

    for (int by = 0; by < grid.by; ++by) {
        for (int bx = 0; bx < grid.bx; ++bx) {
            int gidx = by * grid.bx + bx;
            if (!grid.is_anchor[gidx]) continue;

            AcStrategy strat = grid.type[gidx];
            StrategyInfo info = strategy_info(strat);

            switch (strat) {
                case AcStrategy::DCT8x8:   stats.count_8x8++; break;
                case AcStrategy::DCT16x8:  stats.count_16x8++; break;
                case AcStrategy::DCT8x16:  stats.count_8x16++; break;
                case AcStrategy::DCT16x16: stats.count_16x16++; break;
                case AcStrategy::DCT32x32: stats.count_32x32++; break;
            }

            // Average adaptive quant field across covered 8x8 blocks
            float qf_sum = 0.0f;
            for (int dy = 0; dy < info.by; ++dy) {
                for (int dx = 0; dx < info.bx; ++dx) {
                    qf_sum += quant_field.at(bx + dx, by + dy);
                }
            }
            float qf_avg = qf_sum / static_cast<float>(info.bx * info.by);
            float block_scale = distance / (qf_avg + 0.05f);

            int x0 = bx * 8;
            int y0 = by * 8;

            for (int c = 0; c < 3; ++c) {
                // Quantize + dead-zone + dequantize using Wasm 3.0 Relaxed SIMD
                for (int v = 0; v < info.px_h; ++v) {
                    float* row = coeff_planes.c[c].row(y0 + v) + x0;
                    int32_t* qrow = qblock + v * info.px_w;
                    float* srow = step_buf + v * info.px_w;

                    for (int u = 0; u < info.px_w; ++u) {
                        srow[u] = psychovisual_qweight(u, v, info.px_w, info.px_h, c) * block_scale;
                    }

                    for (int u = 0; u < info.px_w; u += 4) {
                        v128_t vc = wasm_v128_load(row + u);
                        v128_t vs = wasm_v128_load(srow + u);
                        v128_t scaled = wasm_f32x4_div(vc, vs);
                        scaled = wasm_f32x4_relaxed_min(wasm_f32x4_relaxed_max(scaled, vncap), vcap);

                        v128_t abs_s = wasm_f32x4_abs(scaled);
                        v128_t keep_mask = wasm_f32x4_gt(abs_s, vdead);

                        v128_t pos_mask = wasm_f32x4_ge(scaled, vzero);
                        v128_t bias = wasm_i32x4_relaxed_laneselect(vhalf, vnhalf, pos_mask);
                        v128_t q = wasm_i32x4_relaxed_trunc_f32x4(wasm_f32x4_add(scaled, bias));
                        q = wasm_i32x4_relaxed_laneselect(q, vzero_i, keep_mask);

                        wasm_v128_store(qrow + u, q);

                        // Dequantize directly back into coeff_planes
                        v128_t deq = wasm_f32x4_mul(wasm_f32x4_convert_i32x4(q), vs);
                        wasm_v128_store(row + u, deq);
                    }
                }

                // Clear LF sub-block slots before AC scan
                for (int ly = 0; ly < info.lf_h; ++ly) {
                    for (int lx = 0; lx < info.lf_w; ++lx) {
                        qblock[ly * info.px_w + lx] = 0;
                        coeff_planes.c[c].at(x0 + lx, y0 + ly) = 0.0f;
                    }
                }

                // Anti-diagonal zig-zag AC scan + run-length hybrid-uint tokenization
                int max_diag = info.px_w + info.px_h - 2;
                uint32_t zero_run = 0;
                uint32_t block_nz = 0;

                for (int d = 0; d <= max_diag; ++d) {
                    int u_start = (d < info.px_h) ? 0 : (d - info.px_h + 1);
                    int u_end = (d < info.px_w) ? d : (info.px_w - 1);
                    bool rev = (d & 1) != 0;

                    for (int i = u_start; i <= u_end; ++i) {
                        int u = rev ? (u_end - (i - u_start)) : i;
                        int v = d - u;
                        if (u < info.lf_w && v < info.lf_h) continue;

                        int32_t qv = qblock[v * info.px_w + u];
                        if (qv == 0) {
                            zero_run++;
                        } else {
                            block_nz++;
                            uint32_t packed = pack_signed(qv);
                            uint32_t ebits = 0;
                            uint32_t coeff_tok = hybrid_uint_token(packed, ebits);
                            uint32_t run_bucket = zero_run < 3u ? zero_run : 3u;
                            uint32_t sym = (run_bucket << 6) | coeff_tok;
                            token_hist[sym & 255u]++;
                            stats.total_tokens++;
                            extra_bit_total += ebits + (zero_run >= 3u ? 4u : 0u);
                            ac_hash = glorp_fnv1a64_u64(ac_hash,
                                (static_cast<uint64_t>(sym) << 16) ^ static_cast<uint64_t>(zero_run) ^ static_cast<uint64_t>(packed));
                            zero_run = 0;
                        }
                    }
                }
                // End-of-block marker
                token_hist[0]++;
                stats.total_tokens++;
                stats.nonzero_ac += block_nz;
            }
        }
    }

    // Compute ANS / Shannon entropy estimate in bits from token histogram
    double bits = static_cast<double>(extra_bit_total);
    double inv_total = stats.total_tokens > 0 ? (1.0 / static_cast<double>(stats.total_tokens)) : 0.0;
    const double inv_ln2 = 1.0 / log(2.0);
    for (int s = 0; s < 256; ++s) {
        if (token_hist[s] > 0) {
            double p = static_cast<double>(token_hist[s]) * inv_total;
            bits += static_cast<double>(token_hist[s]) * (-log(p) * inv_ln2);
        }
    }
    stats.estimated_bits = static_cast<uint32_t>(bits + 0.5);
    stats.ac_hash = ac_hash;
}

} // namespace jxl
