#include "contour.hpp"
#include "glorp_shim.h"

namespace ms {

namespace {

// Edges: 0 = Top (tl->tr), 1 = Right (tr->br), 2 = Bottom (br->bl), 3 = Left (bl->tl)
struct EdgePair {
    int8_t in_edge;
    int8_t out_edge;
};

struct CellEntry {
    uint8_t count;
    uint8_t used_mask;
    EdgePair segs[2];
};

// 16-case 4-corner bitmask LUT: bit3=tl, bit2=tr, bit1=br, bit0=bl.
// Saddle cases (5 and 10) are resolved dynamically via cell center average.
static constexpr CellEntry LUT_16[16] = {
    {0, 0, {{-1, -1}, {-1, -1}}}, // 0: 0000
    {1, 0, {{ 3,  2}, {-1, -1}}}, // 1: 0001 (bl)
    {1, 0, {{ 2,  1}, {-1, -1}}}, // 2: 0010 (br)
    {1, 0, {{ 3,  1}, {-1, -1}}}, // 3: 0011 (br, bl)
    {1, 0, {{ 1,  0}, {-1, -1}}}, // 4: 0100 (tr)
    {2, 0, {{ 3,  2}, { 1,  0}}}, // 5: 0101 (saddle default: center < iso)
    {1, 0, {{ 2,  0}, {-1, -1}}}, // 6: 0110 (tr, br)
    {1, 0, {{ 3,  0}, {-1, -1}}}, // 7: 0111 (tr, br, bl)
    {1, 0, {{ 0,  3}, {-1, -1}}}, // 8: 1000 (tl)
    {1, 0, {{ 0,  2}, {-1, -1}}}, // 9: 1001 (tl, bl)
    {2, 0, {{ 0,  3}, { 2,  1}}}, // 10: 1010 (saddle default: center < iso)
    {1, 0, {{ 0,  1}, {-1, -1}}}, // 11: 1011 (tl, br, bl)
    {1, 0, {{ 1,  3}, {-1, -1}}}, // 12: 1100 (tl, tr)
    {1, 0, {{ 1,  2}, {-1, -1}}}, // 13: 1101 (tl, tr, bl)
    {1, 0, {{ 2,  3}, {-1, -1}}}, // 14: 1110 (tl, tr, br)
    {0, 0, {{-1, -1}, {-1, -1}}}, // 15: 1111
};

inline float safe_interp(float v0, float v1, float iso) {
    float denom = v1 - v0;
    if (__builtin_fabsf(denom) < 1e-6f) return 0.5f;
    float t = (iso - v0) / denom;
    if (t < 0.0f) return 0.0f;
    if (t > 1.0f) return 1.0f;
    return t;
}

inline Vec2 edge_vertex(const float *field, int w, int cx, int cy, int edge, float iso) {
    float tl = field[cy * w + cx];
    float tr = field[cy * w + cx + 1];
    float br = field[(cy + 1) * w + cx + 1];
    float bl = field[(cy + 1) * w + cx];

    switch (edge) {
        case 0: {
            float t = safe_interp(tl, tr, iso);
            return {static_cast<float>(cx) + t, static_cast<float>(cy)};
        }
        case 1: {
            float t = safe_interp(tr, br, iso);
            return {static_cast<float>(cx + 1), static_cast<float>(cy) + t};
        }
        case 2: {
            float t = safe_interp(bl, br, iso);
            return {static_cast<float>(cx) + t, static_cast<float>(cy + 1)};
        }
        default: {
            float t = safe_interp(tl, bl, iso);
            return {static_cast<float>(cx), static_cast<float>(cy) + t};
        }
    }
}

inline float point_seg_dist_sq(Vec2 p, Vec2 a, Vec2 b) {
    float vx = b.x - a.x;
    float vy = b.y - a.y;
    float wx = p.x - a.x;
    float wy = p.y - a.y;
    float len2 = vx * vx + vy * vy;
    if (len2 <= 1e-12f) {
        return wx * wx + wy * wy;
    }
    float proj = (wx * vx + wy * vy) / len2;
    if (proj < 0.0f) proj = 0.0f;
    if (proj > 1.0f) proj = 1.0f;
    float dx = p.x - (a.x + proj * vx);
    float dy = p.y - (a.y + proj * vy);
    return dx * dx + dy * dy;
}

} // namespace

PolylineArena create_arena(uint32_t max_points, uint32_t max_loops) {
    PolylineArena arena{};
    arena.points = static_cast<Vec2 *>(glorp_malloc(max_points * sizeof(Vec2)));
    arena.point_cap = max_points;
    arena.point_count = 0;
    arena.loops = static_cast<PolylineHeader *>(glorp_malloc(max_loops * sizeof(PolylineHeader)));
    arena.loop_cap = max_loops;
    arena.loop_count = 0;
    return arena;
}

void extract_contours(const float *field, int w, int h, float iso, PolylineArena *arena) {
    int cw = w - 1;
    int ch = h - 1;
    size_t ncells = static_cast<size_t>(cw * ch);
    CellEntry *grid = static_cast<CellEntry *>(glorp_malloc(ncells * sizeof(CellEntry)));

    // 1. Classify every 2x2 cell using 4-corner bitmask LUT + saddle disambiguation
    for (int cy = 0; cy < ch; ++cy) {
        for (int cx = 0; cx < cw; ++cx) {
            float tl = field[cy * w + cx];
            float tr = field[cy * w + cx + 1];
            float br = field[(cy + 1) * w + cx + 1];
            float bl = field[(cy + 1) * w + cx];

            uint8_t mask = (tl >= iso ? 8u : 0u) |
                           (tr >= iso ? 4u : 0u) |
                           (br >= iso ? 2u : 0u) |
                           (bl >= iso ? 1u : 0u);

            CellEntry entry = LUT_16[mask];
            if (mask == 5 || mask == 10) {
                float center = 0.25f * (tl + tr + br + bl);
                if (center >= iso) {
                    if (mask == 5) {
                        entry.segs[0] = {3, 0};
                        entry.segs[1] = {1, 2};
                    } else {
                        entry.segs[0] = {0, 1};
                        entry.segs[1] = {2, 3};
                    }
                }
            }
            grid[cy * cw + cx] = entry;
        }
    }

    // 2. Trace closed polylines by walking connected exit -> neighbor entry edges
    static constexpr int DX[4] = {0, 1, 0, -1};
    static constexpr int DY[4] = {-1, 0, 1, 0};
    static constexpr int OPP_EDGE[4] = {2, 3, 0, 1};

    for (int sy = 0; sy < ch; ++sy) {
        for (int sx = 0; sx < cw; ++sx) {
            CellEntry &start_cell = grid[sy * cw + sx];
            for (uint8_t sidx = 0; sidx < start_cell.count; ++sidx) {
                if (start_cell.used_mask & (1u << sidx)) continue;
                if (arena->loop_count >= arena->loop_cap) break;

                uint32_t loop_start = arena->point_count;
                int cx = sx;
                int cy = sy;
                uint8_t seg_i = sidx;

                while (true) {
                    CellEntry &cell = grid[cy * cw + cx];
                    if (cell.used_mask & (1u << seg_i)) break;
                    cell.used_mask |= static_cast<uint8_t>(1u << seg_i);

                    int out_edge = cell.segs[seg_i].out_edge;
                    if (arena->point_count < arena->point_cap) {
                        arena->points[arena->point_count++] = edge_vertex(field, w, cx, cy, out_edge, iso);
                    }

                    int nx = cx + DX[out_edge];
                    int ny = cy + DY[out_edge];
                    if (nx < 0 || nx >= cw || ny < 0 || ny >= ch) break;

                    int next_in = OPP_EDGE[out_edge];
                    CellEntry &ncell = grid[ny * cw + nx];
                    uint8_t next_seg = 255;
                    for (uint8_t k = 0; k < ncell.count; ++k) {
                        if (ncell.segs[k].in_edge == next_in && !(ncell.used_mask & (1u << k))) {
                            next_seg = k;
                            break;
                        }
                    }
                    if (next_seg == 255) break;
                    cx = nx;
                    cy = ny;
                    seg_i = next_seg;
                }

                uint32_t cnt = arena->point_count - loop_start;
                if (cnt >= 3) {
                    arena->loops[arena->loop_count++] = {loop_start, cnt};
                } else {
                    arena->point_count = loop_start;
                }
            }
        }
    }

    glorp_free(grid);
}

static uint32_t douglas_peucker_open(
    const Vec2 *pts, uint32_t n, float eps2,
    uint8_t *keep, uint32_t *stack_lo, uint32_t *stack_hi, uint32_t stack_cap
) {
    for (uint32_t i = 0; i < n; ++i) keep[i] = 0;
    keep[0] = 1;
    keep[n - 1] = 1;

    uint32_t sp = 0;
    if (n > 2 && sp < stack_cap) {
        stack_lo[sp] = 0;
        stack_hi[sp] = n - 1;
        sp++;
    }

    while (sp > 0) {
        sp--;
        uint32_t lo = stack_lo[sp];
        uint32_t hi = stack_hi[sp];
        if (hi <= lo + 1) continue;

        Vec2 a = pts[lo];
        Vec2 b = pts[hi];
        float max_d2 = -1.0f;
        uint32_t max_idx = lo;

        for (uint32_t i = lo + 1; i < hi; ++i) {
            float d2 = point_seg_dist_sq(pts[i], a, b);
            if (d2 > max_d2) {
                max_d2 = d2;
                max_idx = i;
            }
        }

        if (max_d2 > eps2 && max_idx > lo && max_idx < hi) {
            keep[max_idx] = 1;
            if (sp + 2 <= stack_cap) {
                stack_lo[sp] = lo;
                stack_hi[sp] = max_idx;
                sp++;
                stack_lo[sp] = max_idx;
                stack_hi[sp] = hi;
                sp++;
            }
        }
    }

    uint32_t kept = 0;
    for (uint32_t i = 0; i < n; ++i) {
        if (keep[i]) kept++;
    }
    return kept;
}

ContourMetrics simplify_all_loops(const PolylineArena *src, PolylineArena *dst, float eps) {
    ContourMetrics metrics{};
    metrics.raw_loops = src->loop_count;
    metrics.raw_vertices = src->point_count;

    uint32_t max_loop_pts = 0;
    for (uint32_t i = 0; i < src->loop_count; ++i) {
        if (src->loops[i].count > max_loop_pts) max_loop_pts = src->loops[i].count;
    }
    if (max_loop_pts < 3) return metrics;

    uint32_t buf_n = max_loop_pts + 2;
    Vec2 *tmp = static_cast<Vec2 *>(glorp_malloc(buf_n * sizeof(Vec2)));
    uint8_t *keep = static_cast<uint8_t *>(glorp_malloc(buf_n));
    uint32_t stack_cap = buf_n * 2;
    uint32_t *stack_lo = static_cast<uint32_t *>(glorp_malloc(stack_cap * sizeof(uint32_t)));
    uint32_t *stack_hi = static_cast<uint32_t *>(glorp_malloc(stack_cap * sizeof(uint32_t)));

    float eps2 = eps * eps;

    for (uint32_t li = 0; li < src->loop_count; ++li) {
        const PolylineHeader hdr = src->loops[li];
        const Vec2 *lpts = src->points + hdr.offset;
        uint32_t n = hdr.count;
        if (n < 3) continue;

        // Split closed loop at vertex farthest from vertex 0 into two open chains
        uint32_t split = n / 2;
        float far_d2 = -1.0f;
        for (uint32_t i = 1; i < n; ++i) {
            float dx = lpts[i].x - lpts[0].x;
            float dy = lpts[i].y - lpts[0].y;
            float d2 = dx * dx + dy * dy;
            if (d2 > far_d2) {
                far_d2 = d2;
                split = i;
            }
        }
        if (split == 0 || split >= n) split = n / 2;

        uint32_t out_start = dst->point_count;

        // Chain 1: [0 .. split]
        uint32_t n1 = split + 1;
        for (uint32_t i = 0; i < n1; ++i) tmp[i] = lpts[i];
        douglas_peucker_open(tmp, n1, eps2, keep, stack_lo, stack_hi, stack_cap);
        for (uint32_t i = 0; i < n1 - 1; ++i) {
            if (keep[i] && dst->point_count < dst->point_cap) {
                dst->points[dst->point_count++] = tmp[i];
            }
        }

        // Chain 2: [split .. n-1, 0]
        uint32_t n2 = (n - split) + 1;
        for (uint32_t i = 0; i < n - split; ++i) tmp[i] = lpts[split + i];
        tmp[n2 - 1] = lpts[0];
        douglas_peucker_open(tmp, n2, eps2, keep, stack_lo, stack_hi, stack_cap);
        for (uint32_t i = 0; i < n2 - 1; ++i) {
            if (keep[i] && dst->point_count < dst->point_cap) {
                dst->points[dst->point_count++] = tmp[i];
            }
        }

        uint32_t out_cnt = dst->point_count - out_start;
        if (out_cnt >= 3 && dst->loop_count < dst->loop_cap) {
            dst->loops[dst->loop_count++] = {out_start, out_cnt};
            metrics.simp_vertices += out_cnt;

            // Compute shoelace signed area and Euclidean perimeter
            const Vec2 *op = dst->points + out_start;
            double area2 = 0.0;
            double perim = 0.0;
            for (uint32_t i = 0; i < out_cnt; ++i) {
                uint32_t j = (i + 1 < out_cnt) ? (i + 1) : 0;
                area2 += static_cast<double>(op[i].x) * static_cast<double>(op[j].y) -
                         static_cast<double>(op[j].x) * static_cast<double>(op[i].y);
                float dx = op[j].x - op[i].x;
                float dy = op[j].y - op[i].y;
                perim += static_cast<double>(__builtin_sqrtf(dx * dx + dy * dy));
            }
            metrics.scaled_area_sum += static_cast<int64_t>(area2 * 500.0);
            metrics.scaled_perim_sum += static_cast<uint64_t>(perim * 1000.0);
        } else {
            dst->point_count = out_start;
        }
    }

    glorp_free(stack_hi);
    glorp_free(stack_lo);
    glorp_free(keep);
    glorp_free(tmp);
    return metrics;
}

} // namespace ms
