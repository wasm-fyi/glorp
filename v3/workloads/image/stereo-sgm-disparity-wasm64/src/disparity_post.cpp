#include "disparity_post.hpp"

#include <math.h>
#include <string.h>

namespace sgm {

namespace {

inline void sort2(int16_t &a, int16_t &b) {
    if (a > b) {
        int16_t t = a;
        a = b;
        b = t;
    }
}

// Optimal 19-comparator 9-element median network
inline int16_t median9(int16_t p[9]) {
    sort2(p[1], p[2]); sort2(p[4], p[5]); sort2(p[7], p[8]);
    sort2(p[0], p[1]); sort2(p[3], p[4]); sort2(p[6], p[7]);
    sort2(p[1], p[2]); sort2(p[4], p[5]); sort2(p[7], p[8]);
    sort2(p[0], p[3]); sort2(p[5], p[8]); sort2(p[4], p[7]);
    sort2(p[3], p[6]); sort2(p[1], p[4]); sort2(p[2], p[5]);
    sort2(p[4], p[7]); sort2(p[4], p[2]); sort2(p[6], p[4]);
    sort2(p[4], p[2]);
    return p[4];
}

inline int iabs16(int v) { return v < 0 ? -v : v; }

// Remove small isolated disparity blobs using 4-connected BFS
uint32_t filter_speckles(int16_t *disp, int min_region, int max_diff) {
    constexpr int N = IMG_W * IMG_H;
    ArenaBuffer<uint8_t> visited(N);
    ArenaBuffer<int32_t> queue(N);
    uint32_t removed = 0;

    static constexpr int DX[4] = { 1, -1, 0, 0 };
    static constexpr int DY[4] = { 0, 0, 1, -1 };

    for (int y = 0; y < IMG_H; ++y) {
        for (int x = 0; x < IMG_W; ++x) {
            const int start = y * IMG_W + x;
            if (visited[start] || disp[start] == INVALID_DISP) continue;

            int head = 0;
            int tail = 0;
            queue[tail++] = start;
            visited[start] = 1;

            while (head < tail) {
                const int cur = queue[head++];
                const int cx = cur % IMG_W;
                const int cy = cur / IMG_W;
                const int16_t cd = disp[cur];

                for (int k = 0; k < 4; ++k) {
                    const int nx = cx + DX[k];
                    const int ny = cy + DY[k];
                    if (nx < 0 || nx >= IMG_W || ny < 0 || ny >= IMG_H) continue;
                    const int nidx = ny * IMG_W + nx;
                    if (visited[nidx] || disp[nidx] == INVALID_DISP) continue;
                    if (iabs16(static_cast<int>(disp[nidx]) - static_cast<int>(cd)) <= max_diff) {
                        visited[nidx] = 1;
                        queue[tail++] = nidx;
                    }
                }
            }

            if (tail < min_region) {
                for (int i = 0; i < tail; ++i) {
                    disp[queue[i]] = INVALID_DISP;
                }
                removed += static_cast<uint32_t>(tail);
            }
        }
    }
    return removed;
}

} // namespace

void extract_and_refine_disparity(
    const uint16_t *agg_vol,
    const StereoPair &scene,
    const SgmConfig &cfg,
    int16_t *disp_q4_out,
    SgmMetrics &metrics_out) {

    constexpr int N = IMG_W * IMG_H;
    metrics_out = SgmMetrics{};

    ArenaBuffer<int16_t> disp_left_q4(N);
    ArenaBuffer<int8_t> disp_right_int(N);

    // 1. Left Winner-Takes-All + uniqueness ratio + quadratic sub-pixel interpolation
    for (int y = 0; y < IMG_H; ++y) {
        for (int x = 0; x < IMG_W; ++x) {
            const int pix = y * IMG_W + x;
            const uint16_t *s = agg_vol + pix * MAX_DISP;

            uint16_t best_cost = 65535u;
            int best_d = 0;
            for (int d = 0; d < MAX_DISP; ++d) {
                if (s[d] < best_cost) {
                    best_cost = s[d];
                    best_d = d;
                }
            }

            // Find best non-adjacent disparity for uniqueness check
            uint16_t second_cost = 65535u;
            for (int d = 0; d < MAX_DISP; ++d) {
                if (d >= best_d - 1 && d <= best_d + 1) continue;
                if (s[d] < second_cost) {
                    second_cost = s[d];
                }
            }

            const uint32_t thresh = static_cast<uint32_t>(best_cost) * (100u + static_cast<uint32_t>(cfg.uniqueness_pct));
            if (static_cast<uint32_t>(second_cost) * 100u < thresh) {
                disp_left_q4[pix] = INVALID_DISP;
                continue;
            }

            // Quadratic sub-pixel refinement (stored in Q4.4 fixed-point: 16 units = 1 px)
            int32_t sub_q4 = best_d * 16;
            if (best_d > 0 && best_d < MAX_DISP - 1) {
                const int32_t c_prev = static_cast<int32_t>(s[best_d - 1]);
                const int32_t c_curr = static_cast<int32_t>(s[best_d]);
                const int32_t c_next = static_cast<int32_t>(s[best_d + 1]);
                const int32_t denom = 2 * (c_prev - 2 * c_curr + c_next);
                if (denom > 0) {
                    int32_t delta = ((c_prev - c_next) * 16) / denom;
                    if (delta < -8) delta = -8;
                    if (delta > 8) delta = 8;
                    sub_q4 += delta;
                }
            }
            disp_left_q4[pix] = static_cast<int16_t>(sub_q4);
        }
    }

    // 2. Right WTA directly from aggregated cost volume: S_R(xr, y, d) = S_L(xr + d, y, d)
    for (int y = 0; y < IMG_H; ++y) {
        for (int xr = 0; xr < IMG_W; ++xr) {
            uint16_t best_cost = 65535u;
            int best_d = 0;
            const int d_max = (IMG_W - 1 - xr < MAX_DISP - 1) ? (IMG_W - 1 - xr) : (MAX_DISP - 1);
            for (int d = 0; d <= d_max; ++d) {
                const uint16_t c = agg_vol[(y * IMG_W + (xr + d)) * MAX_DISP + d];
                if (c < best_cost) {
                    best_cost = c;
                    best_d = d;
                }
            }
            disp_right_int[y * IMG_W + xr] = static_cast<int8_t>(best_d);
        }
    }

    // Left-Right Consistency (LRC) check
    for (int y = 0; y < IMG_H; ++y) {
        for (int x = 0; x < IMG_W; ++x) {
            const int pix = y * IMG_W + x;
            const int16_t dq = disp_left_q4[pix];
            if (dq == INVALID_DISP) continue;
            const int d_int = (dq + 8) >> 4;
            const int xr = x - d_int;
            if (xr < 0 || xr >= IMG_W) {
                disp_left_q4[pix] = INVALID_DISP;
                continue;
            }
            const int dr = static_cast<int>(disp_right_int[y * IMG_W + xr]);
            if (iabs16(d_int - dr) > cfg.lr_max_diff) {
                disp_left_q4[pix] = INVALID_DISP;
            }
        }
    }

    // 3. Connected-component speckle rejection
    metrics_out.speckles_removed = filter_speckles(disp_left_q4.data(), cfg.speckle_min_region, cfg.speckle_max_diff);

    uint32_t valid_cnt = 0;
    for (int i = 0; i < N; ++i) {
        if (disp_left_q4[i] != INVALID_DISP) ++valid_cnt;
    }
    metrics_out.valid_before_fill = valid_cnt;

    // 4. Horizontal background-preserving hole filling for occluded/invalid pixels
    ArenaBuffer<int16_t> filled(N);
    uint32_t holes = 0;
    for (int y = 0; y < IMG_H; ++y) {
        for (int x = 0; x < IMG_W; ++x) {
            const int pix = y * IMG_W + x;
            if (disp_left_q4[pix] != INVALID_DISP) {
                filled[pix] = disp_left_q4[pix];
                continue;
            }
            // Search left and right along scanline for nearest valid neighbors;
            // pick the smaller (background) disparity as occlusions belong to background!
            int16_t d_l = INVALID_DISP;
            for (int lx = x - 1; lx >= 0; --lx) {
                if (disp_left_q4[y * IMG_W + lx] != INVALID_DISP) {
                    d_l = disp_left_q4[y * IMG_W + lx];
                    break;
                }
            }
            int16_t d_r = INVALID_DISP;
            for (int rx = x + 1; rx < IMG_W; ++rx) {
                if (disp_left_q4[y * IMG_W + rx] != INVALID_DISP) {
                    d_r = disp_left_q4[y * IMG_W + rx];
                    break;
                }
            }
            if (d_l != INVALID_DISP && d_r != INVALID_DISP) {
                filled[pix] = (d_l < d_r) ? d_l : d_r;
            } else if (d_l != INVALID_DISP) {
                filled[pix] = d_l;
            } else if (d_r != INVALID_DISP) {
                filled[pix] = d_r;
            } else {
                filled[pix] = 48; // fallback 3.0 px
            }
            ++holes;
        }
    }
    metrics_out.holes_filled = holes;

    // 5. 3x3 median filter (9-element sorting network)
    for (int y = 0; y < IMG_H; ++y) {
        const int ym = (y > 0) ? (y - 1) : 0;
        const int yp = (y + 1 < IMG_H) ? (y + 1) : (IMG_H - 1);
        for (int x = 0; x < IMG_W; ++x) {
            const int xm = (x > 0) ? (x - 1) : 0;
            const int xp = (x + 1 < IMG_W) ? (x + 1) : (IMG_W - 1);
            int16_t win[9] = {
                filled[ym * IMG_W + xm], filled[ym * IMG_W + x], filled[ym * IMG_W + xp],
                filled[y  * IMG_W + xm], filled[y  * IMG_W + x], filled[y  * IMG_W + xp],
                filled[yp * IMG_W + xm], filled[yp * IMG_W + x], filled[yp * IMG_W + xp],
            };
            disp_q4_out[y * IMG_W + x] = median9(win);
        }
    }

    // 6. Evaluate non-occluded disparity error against ground truth
    double err_sum = 0.0;
    uint32_t eval_n = 0;
    uint32_t bad1 = 0;
    uint32_t bad2 = 0;
    for (int y = 2; y < IMG_H - 2; ++y) {
        for (int x = MAX_DISP; x < IMG_W - 2; ++x) {
            const int pix = y * IMG_W + x;
            if (scene.gt_occ[pix]) continue;
            const float d_est = static_cast<float>(disp_q4_out[pix]) * (1.0f / 16.0f);
            const float err = fabsf(d_est - scene.gt_disp[pix]);
            err_sum += static_cast<double>(err);
            ++eval_n;
            if (err > 1.0f) ++bad1;
            if (err > 2.0f) ++bad2;
        }
    }
    metrics_out.non_occ_eval_count = eval_n;
    metrics_out.bad1_count = bad1;
    metrics_out.bad2_count = bad2;
    metrics_out.mae_q12 = (eval_n > 0)
        ? static_cast<uint32_t>((err_sum / static_cast<double>(eval_n)) * 4096.0 + 0.5)
        : 0u;
}

} // namespace sgm
