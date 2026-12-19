#include "adaptive_quant.hpp"

namespace jxl {

void compute_adaptive_quant_field(const Image3F& xyb, float distance, Plane<float>& quant_field) {
    const int w = xyb.width;
    const int h = xyb.height;
    const int bx_n = w / 8;
    const int by_n = h / 8;

    Plane<float> raw_qf;
    raw_qf.alloc(bx_n, by_n);

    const float base_scale = 0.65f / (distance + 0.25f);

    for (int by = 0; by < by_n; ++by) {
        for (int bx = 0; bx < bx_n; ++bx) {
            float sum_y = 0.0f;
            float sum_hf = 0.0f;
            float sum_chroma = 0.0f;

            for (int dy = 0; dy < 8; ++dy) {
                int y = by * 8 + dy;
                int ym = y > 0 ? y - 1 : 0;
                int yp = y + 1 < h ? y + 1 : h - 1;
                const float* row_y = xyb.c[1].row(y);
                const float* row_ym = xyb.c[1].row(ym);
                const float* row_yp = xyb.c[1].row(yp);
                const float* row_x = xyb.c[0].row(y);

                for (int dx = 0; dx < 8; ++dx) {
                    int x = bx * 8 + dx;
                    int xm = x > 0 ? x - 1 : 0;
                    int xp = x + 1 < w ? x + 1 : w - 1;

                    float yc = row_y[x];
                    sum_y += yc;

                    // Discrete Laplacian / high-frequency masking energy
                    float lap = 4.0f * yc - row_ym[x] - row_yp[x] - row_y[xm] - row_y[xp];
                    sum_hf += fabsf(lap);
                    sum_chroma += fabsf(row_x[x]);
                }
            }

            float mean_y = sum_y * (1.0f / 64.0f);
            float hf_activity = sum_hf * (1.0f / 64.0f);
            float chroma_act = sum_chroma * (1.0f / 64.0f);

            // Psychovisual masking: smooth/bright-midtone areas get higher precision (larger quant_field),
            // busy textured areas allow coarser quantization (smaller quant_field).
            float masking = 1.0f / (1.0f + 9.5f * hf_activity + 2.2f * chroma_act);
            float lum_boost = 1.0f + 0.35f * (1.0f - fabsf(mean_y - 0.45f));
            float qval = clampf(base_scale * (0.45f + 1.15f * masking) * lum_boost, 0.18f, 3.20f);
            raw_qf.at(bx, by) = qval;
        }
    }

    // 3x3 spatial diffusion of quant field so adjacent blocks transition smoothly
    for (int by = 0; by < by_n; ++by) {
        for (int bx = 0; bx < bx_n; ++bx) {
            float acc = raw_qf.at(bx, by) * 0.5f;
            float wsum = 0.5f;
            for (int oy = -1; oy <= 1; ++oy) {
                for (int ox = -1; ox <= 1; ++ox) {
                    if (ox == 0 && oy == 0) continue;
                    int nx = clampi(bx + ox, 0, bx_n - 1);
                    int ny = clampi(by + oy, 0, by_n - 1);
                    float wt = (ox == 0 || oy == 0) ? 0.085f : 0.04f;
                    acc += raw_qf.at(nx, ny) * wt;
                    wsum += wt;
                }
            }
            quant_field.at(bx, by) = acc / wsum;
        }
    }
}

namespace {

struct BlockMetrics {
    float var_y;
    float grad_h;
    float grad_v;
    float qf_spread;
};

BlockMetrics measure_region(const Image3F& xyb, const Plane<float>& qf,
                            int bx0, int by0, int bw, int bh) {
    const int x0 = bx0 * 8;
    const int y0 = by0 * 8;
    const int pw = bw * 8;
    const int ph = bh * 8;

    float sum = 0.0f;
    float sum2 = 0.0f;
    float gh = 0.0f;
    float gv = 0.0f;

    for (int y = y0; y < y0 + ph; ++y) {
        const float* ry = xyb.c[1].row(y);
        const float* ryp = (y + 1 < y0 + ph) ? xyb.c[1].row(y + 1) : ry;
        for (int x = x0; x < x0 + pw; ++x) {
            float v = ry[x];
            sum += v;
            sum2 += v * v;
            if (x + 1 < x0 + pw) gh += fabsf(ry[x + 1] - v);
            gv += fabsf(ryp[x] - v);
        }
    }

    float n = static_cast<float>(pw * ph);
    float mean = sum / n;
    float var = sum2 / n - mean * mean;
    if (var < 0.0f) var = 0.0f;

    float qmin = 1e9f, qmax = -1e9f;
    for (int by = by0; by < by0 + bh; ++by) {
        for (int bx = bx0; bx < bx0 + bw; ++bx) {
            float q = qf.at(bx, by);
            if (q < qmin) qmin = q;
            if (q > qmax) qmax = q;
        }
    }

    return { var, gh / n, gv / n, qmax - qmin };
}

void mark_block(AcStrategyGrid& grid, int bx0, int by0, AcStrategy strat) {
    StrategyInfo info = strategy_info(strat);
    for (int dy = 0; dy < info.by; ++dy) {
        for (int dx = 0; dx < info.bx; ++dx) {
            int idx = (by0 + dy) * grid.bx + (bx0 + dx);
            grid.type[idx] = strat;
            grid.is_anchor[idx] = (dx == 0 && dy == 0) ? 1 : 0;
        }
    }
}

} // namespace

void select_ac_strategies(const Image3F& xyb, const Plane<float>& quant_field, AcStrategyGrid& grid) {
    const int bx_n = grid.bx;
    const int by_n = grid.by;

    // Hierarchical top-down VarDCT block partitioning: 32x32 -> 16x16 -> (16x8 / 8x16) -> 8x8
    for (int by = 0; by < by_n; by += 4) {
        for (int bx = 0; bx < bx_n; bx += 4) {
            BlockMetrics m32 = measure_region(xyb, quant_field, bx, by, 4, 4);
            // Smooth, low-variance regions with uniform quant field -> 32x32 DCT
            if (m32.var_y < 0.0085f && (m32.grad_h + m32.grad_v) < 0.032f && m32.qf_spread < 0.35f) {
                mark_block(grid, bx, by, AcStrategy::DCT32x32);
                continue;
            }

            // Otherwise inspect 2x2 quadrants of 16x16 blocks
            for (int qy = 0; qy < 4; qy += 2) {
                for (int qx = 0; qx < 4; qx += 2) {
                    int bbx = bx + qx;
                    int bby = by + qy;
                    BlockMetrics m16 = measure_region(xyb, quant_field, bbx, bby, 2, 2);

                    if (m16.var_y < 0.018f && (m16.grad_h + m16.grad_v) < 0.055f && m16.qf_spread < 0.45f) {
                        mark_block(grid, bbx, bby, AcStrategy::DCT16x16);
                        continue;
                    }

                    // Check strong directional anisotropy for rectangular 16x8 or 8x16 transforms
                    float aniso_h = (m16.grad_v + 1e-4f) / (m16.grad_h + 1e-4f);
                    float aniso_v = (m16.grad_h + 1e-4f) / (m16.grad_v + 1e-4f);

                    if (aniso_h > 1.38f && m16.grad_h < 0.042f) {
                        // Horizontally smooth -> two stacked 16x8 blocks
                        mark_block(grid, bbx, bby, AcStrategy::DCT16x8);
                        mark_block(grid, bbx, bby + 1, AcStrategy::DCT16x8);
                    } else if (aniso_v > 1.38f && m16.grad_v < 0.042f) {
                        // Vertically smooth -> two side-by-side 8x16 blocks
                        mark_block(grid, bbx, bby, AcStrategy::DCT8x16);
                        mark_block(grid, bbx + 1, bby, AcStrategy::DCT8x16);
                    } else {
                        // High-detail edges/corners -> four 8x8 blocks
                        mark_block(grid, bbx,     bby,     AcStrategy::DCT8x8);
                        mark_block(grid, bbx + 1, bby,     AcStrategy::DCT8x8);
                        mark_block(grid, bbx,     bby + 1, AcStrategy::DCT8x8);
                        mark_block(grid, bbx + 1, bby + 1, AcStrategy::DCT8x8);
                    }
                }
            }
        }
    }
}

} // namespace jxl
