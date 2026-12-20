module inflator;

import costmap;

extern(C) @nogc nothrow:

struct CellEntry {
    ushort x;
    ushort y;
    ushort src_x;
    ushort src_y;
}

enum uint MAX_QUEUE_CELLS = MAP_CELLS * 4;
enum uint INF_DIST_SQ = 1_000_000_000;

__gshared CellEntry[MAX_QUEUE_CELLS] g_queue;
__gshared int[MAX_DIST_SQ + 2] g_bin_head;
__gshared int[MAX_QUEUE_CELLS] g_next_in_bin;
__gshared uint[MAP_CELLS] g_best_sq;

// Exact 2D Felzenszwalb-Huttenlocher EDT scratch buffers
__gshared uint[MAP_CELLS] g_edt_tmp;
__gshared uint[MAP_CELLS] g_edt_sq;
__gshared int[MAP_W + 2] g_fh_v;
__gshared double[MAP_W + 2] g_fh_z;

private void enqueue_cell(
    uint dist_sq,
    ushort x,
    ushort y,
    ushort sx,
    ushort sy,
    ref uint q_len
) {
    if (dist_sq > MAX_DIST_SQ || q_len >= MAX_QUEUE_CELLS) return;
    uint id = q_len++;
    g_queue[id] = CellEntry(x, y, sx, sy);
    g_next_in_bin[id] = g_bin_head[dist_sq];
    g_bin_head[dist_sq] = cast(int)id;
}

// Nav2-style bucketed wavefront Euclidean distance inflation
void inflate_wavefront(
    const ubyte* static_grid,
    ubyte* out_grid,
    const InflationCache* cache,
    const InflationParams* params
) {
    uint cr = cache.cell_radius;
    uint max_sq = cr * cr;
    if (max_sq > MAX_DIST_SQ) max_sq = MAX_DIST_SQ;

    for (uint i = 0; i < MAP_CELLS; i++) {
        out_grid[i] = static_grid[i];
        g_best_sq[i] = INF_DIST_SQ;
    }
    for (uint d = 0; d <= max_sq; d++) {
        g_bin_head[d] = -1;
    }

    uint q_len = 0;
    for (uint y = 0; y < MAP_H; y++) {
        for (uint x = 0; x < MAP_W; x++) {
            uint idx = y * MAP_W + x;
            if (static_grid[idx] == LETHAL_OBSTACLE) {
                g_best_sq[idx] = 0;
                enqueue_cell(0, cast(ushort)x, cast(ushort)y, cast(ushort)x, cast(ushort)y, q_len);
            }
        }
    }

    for (uint d = 0; d <= max_sq; d++) {
        int cur = g_bin_head[d];
        while (cur >= 0) {
            CellEntry e = g_queue[cur];
            cur = g_next_in_bin[cur];

            uint idx = cast(uint)e.y * MAP_W + cast(uint)e.x;
            if (d > g_best_sq[idx]) continue;

            uint dx = (e.x >= e.src_x) ? cast(uint)(e.x - e.src_x) : cast(uint)(e.src_x - e.x);
            uint dy = (e.y >= e.src_y) ? cast(uint)(e.y - e.src_y) : cast(uint)(e.src_y - e.y);
            if (dx > cr || dy > cr) continue;

            ubyte old_cost = out_grid[idx];
            if (old_cost != NO_INFORMATION || params.inflate_unknown) {
                ubyte new_cost = cache.cached_costs[dx * LUT_STRIDE + dy];
                if (old_cost == NO_INFORMATION || new_cost > old_cost) {
                    out_grid[idx] = new_cost;
                }
            }

            // Expand 4-connected neighbors using exact squared-distance relaxation
            if (e.x > 0) {
                uint nidx = idx - 1;
                uint ndx = (e.x - 1 >= e.src_x) ? cast(uint)(e.x - 1 - e.src_x) : cast(uint)(e.src_x - (e.x - 1));
                uint nd_sq = ndx * ndx + dy * dy;
                if (nd_sq <= max_sq && nd_sq < g_best_sq[nidx]) {
                    g_best_sq[nidx] = nd_sq;
                    enqueue_cell(nd_sq, cast(ushort)(e.x - 1), e.y, e.src_x, e.src_y, q_len);
                }
            }
            if (e.x + 1 < MAP_W) {
                uint nidx = idx + 1;
                uint ndx = (e.x + 1 >= e.src_x) ? cast(uint)(e.x + 1 - e.src_x) : cast(uint)(e.src_x - (e.x + 1));
                uint nd_sq = ndx * ndx + dy * dy;
                if (nd_sq <= max_sq && nd_sq < g_best_sq[nidx]) {
                    g_best_sq[nidx] = nd_sq;
                    enqueue_cell(nd_sq, cast(ushort)(e.x + 1), e.y, e.src_x, e.src_y, q_len);
                }
            }
            if (e.y > 0) {
                uint nidx = idx - MAP_W;
                uint ndy = (e.y - 1 >= e.src_y) ? cast(uint)(e.y - 1 - e.src_y) : cast(uint)(e.src_y - (e.y - 1));
                uint nd_sq = dx * dx + ndy * ndy;
                if (nd_sq <= max_sq && nd_sq < g_best_sq[nidx]) {
                    g_best_sq[nidx] = nd_sq;
                    enqueue_cell(nd_sq, e.x, cast(ushort)(e.y - 1), e.src_x, e.src_y, q_len);
                }
            }
            if (e.y + 1 < MAP_H) {
                uint nidx = idx + MAP_W;
                uint ndy = (e.y + 1 >= e.src_y) ? cast(uint)(e.y + 1 - e.src_y) : cast(uint)(e.src_y - (e.y + 1));
                uint nd_sq = dx * dx + ndy * ndy;
                if (nd_sq <= max_sq && nd_sq < g_best_sq[nidx]) {
                    g_best_sq[nidx] = nd_sq;
                    enqueue_cell(nd_sq, e.x, cast(ushort)(e.y + 1), e.src_x, e.src_y, q_len);
                }
            }
        }
    }
}

// 1D Felzenszwalb-Huttenlocher squared distance transform helper
private void edt_1d(const uint* f, uint* d, uint n, uint stride) {
    int k = 0;
    g_fh_v[0] = 0;
    g_fh_z[0] = -1.0e20;
    g_fh_z[1] =  1.0e20;

    for (uint q = 1; q < n; q++) {
        double fq = cast(double)f[q * stride];
        double s;
        while (true) {
            int vk = g_fh_v[k];
            double fvk = cast(double)f[cast(uint)vk * stride];
            s = ((fq + cast(double)(q * q)) - (fvk + cast(double)(vk * vk))) / (2.0 * cast(double)(cast(int)q - vk));
            if (s > g_fh_z[k]) break;
            k--;
        }
        k++;
        g_fh_v[k] = cast(int)q;
        g_fh_z[k] = s;
        g_fh_z[k + 1] = 1.0e20;
    }

    k = 0;
    for (uint q = 0; q < n; q++) {
        while (g_fh_z[k + 1] < cast(double)q) {
            k++;
        }
        int vk = g_fh_v[k];
        int diff = cast(int)q - vk;
        uint val = cast(uint)(diff * diff) + f[cast(uint)vk * stride];
        if (val > INF_DIST_SQ) val = INF_DIST_SQ;
        d[q * stride] = val;
    }
}

void compute_edt_exact(const ubyte* static_grid, uint* out_sq_dist) {
    for (uint i = 0; i < MAP_CELLS; i++) {
        g_edt_tmp[i] = (static_grid[i] == LETHAL_OBSTACLE) ? 0 : INF_DIST_SQ;
    }
    // Transform along columns (x fixed, y varies)
    for (uint x = 0; x < MAP_W; x++) {
        edt_1d(&g_edt_tmp[x], &out_sq_dist[x], MAP_H, MAP_W);
    }
    // Transform along rows (y fixed, x varies)
    for (uint y = 0; y < MAP_H; y++) {
        for (uint x = 0; x < MAP_W; x++) {
            g_edt_tmp[y * MAP_W + x] = out_sq_dist[y * MAP_W + x];
        }
        edt_1d(&g_edt_tmp[y * MAP_W], &out_sq_dist[y * MAP_W], MAP_W, 1);
    }
}

// Rasterize oriented rectangular robot footprint edges and evaluate max cost (Nav2 style)
int evaluate_footprint_cost(
    const ubyte* costmap,
    double cx_m,
    double cy_m,
    double yaw,
    double half_len_m,
    double half_wid_m,
    double resolution
) {
    double c = fcos_d(yaw);
    double s = fsin_d(yaw);
    double[4] lx = [ half_len_m,  half_len_m, -half_len_m, -half_len_m];
    double[4] ly = [-half_wid_m,  half_wid_m,  half_wid_m, -half_wid_m];
    int[4] vx;
    int[4] vy;

    for (uint i = 0; i < 4; i++) {
        double wx = cx_m + c * lx[i] - s * ly[i];
        double wy = cy_m + s * lx[i] + c * ly[i];
        vx[i] = cast(int)(wx / resolution);
        vy[i] = cast(int)(wy / resolution);
        if (vx[i] < 0 || vx[i] >= cast(int)MAP_W || vy[i] < 0 || vy[i] >= cast(int)MAP_H) {
            return -1; // Out of bounds
        }
    }

    int max_cost = 0;
    for (uint e = 0; e < 4; e++) {
        int x0 = vx[e];
        int y0 = vy[e];
        int x1 = vx[(e + 1) & 3];
        int y1 = vy[(e + 1) & 3];

        int dx = x1 - x0; if (dx < 0) dx = -dx;
        int dy = y1 - y0; if (dy < 0) dy = -dy;
        int sx = x0 < x1 ? 1 : -1;
        int sy = y0 < y1 ? 1 : -1;
        int err = dx - dy;

        while (true) {
            ubyte cell = costmap[cast(uint)y0 * MAP_W + cast(uint)x0];
            if (cell == LETHAL_OBSTACLE) return LETHAL_OBSTACLE;
            if (cell == NO_INFORMATION) return NO_INFORMATION;
            if (cast(int)cell > max_cost) max_cost = cast(int)cell;
            if (x0 == x1 && y0 == y1) break;
            int e2 = 2 * err;
            if (e2 > -dy) { err -= dy; x0 += sx; }
            if (e2 <  dx) { err += dx; y0 += sy; }
        }
    }
    return max_cost;
}
