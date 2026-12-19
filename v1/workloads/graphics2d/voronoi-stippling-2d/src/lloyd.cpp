#include "lloyd.hpp"
#include "glorp_shim.h"
#include "stb_perlin.h"
#include <math.h>

namespace {

inline uint64_t splitmix64(uint64_t& state) {
    state += 0x9E3779B97F4A7C15ULL;
    uint64_t z = state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
    return z ^ (z >> 31);
}

inline double rand_u01(uint64_t& state) {
    return static_cast<double>(splitmix64(state) >> 11) * (1.0 / 9007199254740992.0);
}

bool point_in_convex_poly(const Poly2D& poly, double x, double y) {
    if (poly.count < 3) return false;
    bool has_pos = false;
    bool has_neg = false;
    for (int32_t i = 0; i < poly.count; i++) {
        Vec2 a = poly.pts[i];
        Vec2 b = poly.pts[(i + 1) % poly.count];
        double cross = (b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x);
        if (cross > 1e-9) has_pos = true;
        else if (cross < -1e-9) has_neg = true;
        if (has_pos && has_neg) return false;
    }
    return true;
}

} // namespace

void DensityGrid::init_scene(int scene_id) {
    if (!values) {
        values = static_cast<float*>(glorp_malloc(static_cast<size_t>(W * H) * sizeof(float)));
    }
    for (int32_t y = 0; y < H; y++) {
        double ny = (static_cast<double>(y) + 0.5) / static_cast<double>(H);
        for (int32_t x = 0; x < W; x++) {
            double nx = (static_cast<double>(x) + 0.5) / static_cast<double>(W);
            float fbm = stb_perlin_fbm_noise3(
                static_cast<float>(nx * 3.5),
                static_cast<float>(ny * 3.5),
                static_cast<float>(scene_id) * 0.73f,
                2.0f,
                0.5f,
                4
            );
            double d = 0.0;
            if (scene_id == 0) {
                // Organic multi-focal portrait-style density + FBM modulation
                double dx1 = nx - 0.38;
                double dy1 = ny - 0.42;
                double g1 = exp(-14.0 * (dx1 * dx1 + dy1 * dy1));
                double dx2 = nx - 0.68;
                double dy2 = ny - 0.62;
                double g2 = exp(-18.0 * (dx2 * dx2 + dy2 * dy2));
                d = 0.06 + 0.55 * g1 + 0.45 * g2 + 0.25 * (0.5 + 0.5 * static_cast<double>(fbm));
            } else {
                // Concentric ring target + turbulent noise
                double rx = nx - 0.5;
                double ry = ny - 0.5;
                double r = sqrt(rx * rx + ry * ry);
                double ring = 0.5 + 0.5 * cos(r * 22.0);
                double falloff = exp(-4.5 * r * r);
                d = 0.04 + 0.70 * ring * falloff + 0.22 * (0.5 + 0.5 * static_cast<double>(fbm));
            }
            if (d < 0.02) d = 0.02;
            if (d > 1.0) d = 1.0;
            values[y * W + x] = static_cast<float>(d);
        }
    }
}

float DensityGrid::sample_nearest(int32_t x, int32_t y) const {
    if (x < 0) x = 0;
    if (x >= W) x = W - 1;
    if (y < 0) y = 0;
    if (y >= H) y = H - 1;
    return values[y * W + x];
}

void init_stipple_sites(const DensityGrid& grid, Vec2* sites, int32_t n_sites, uint64_t seed) {
    uint64_t rng = seed;
    int32_t placed = 0;
    int32_t attempts = 0;

    while (placed < n_sites && attempts < n_sites * 64) {
        attempts++;
        double x = (0.02 + 0.96 * rand_u01(rng)) * static_cast<double>(DensityGrid::W);
        double y = (0.02 + 0.96 * rand_u01(rng)) * static_cast<double>(DensityGrid::H);
        double rho = static_cast<double>(grid.sample_nearest(static_cast<int32_t>(x), static_cast<int32_t>(y)));
        if (rand_u01(rng) <= rho) {
            // Avoid exact duplicate site coordinates
            bool too_close = false;
            for (int32_t j = 0; j < placed; j++) {
                double dx = sites[j].x - x;
                double dy = sites[j].y - y;
                if (dx * dx + dy * dy < 0.25) {
                    too_close = true;
                    break;
                }
            }
            if (!too_close) {
                sites[placed++] = {x, y};
            }
        }
    }

    while (placed < n_sites) {
        double x = (0.05 + 0.90 * rand_u01(rng)) * static_cast<double>(DensityGrid::W);
        double y = (0.05 + 0.90 * rand_u01(rng)) * static_cast<double>(DensityGrid::H);
        sites[placed++] = {x, y};
    }
}

LloydStats lloyd_relax_step(const DensityGrid& grid, DelaunayMesh& mesh, Vec2* sites, int32_t n_sites) {
    const double dw = static_cast<double>(DensityGrid::W);
    const double dh = static_cast<double>(DensityGrid::H);

    mesh.build(sites, n_sites, dw, dh);

    LloydStats stats{0.0, 0.0, 0.0};
    Poly2D cell{};

    for (int32_t i = 0; i < n_sites; i++) {
        mesh.extract_voronoi_cell(i, dw, dh, cell);
        if (cell.count < 3) continue;

        stats.total_cell_area += fabs(polygon_area(cell.pts, cell.count));

        double min_x = cell.pts[0].x;
        double max_x = cell.pts[0].x;
        double min_y = cell.pts[0].y;
        double max_y = cell.pts[0].y;
        for (int32_t k = 1; k < cell.count; k++) {
            if (cell.pts[k].x < min_x) min_x = cell.pts[k].x;
            if (cell.pts[k].x > max_x) max_x = cell.pts[k].x;
            if (cell.pts[k].y < min_y) min_y = cell.pts[k].y;
            if (cell.pts[k].y > max_y) max_y = cell.pts[k].y;
        }

        int32_t x0 = static_cast<int32_t>(floor(min_x));
        int32_t x1 = static_cast<int32_t>(ceil(max_x));
        int32_t y0 = static_cast<int32_t>(floor(min_y));
        int32_t y1 = static_cast<int32_t>(ceil(max_y));
        if (x0 < 0) x0 = 0;
        if (x1 >= DensityGrid::W) x1 = DensityGrid::W - 1;
        if (y0 < 0) y0 = 0;
        if (y1 >= DensityGrid::H) y1 = DensityGrid::H - 1;

        double sum_w = 0.0;
        double sum_wx = 0.0;
        double sum_wy = 0.0;

        for (int32_t py = y0; py <= y1; py++) {
            double cy = static_cast<double>(py) + 0.5;
            for (int32_t px = x0; px <= x1; px++) {
                double cx = static_cast<double>(px) + 0.5;
                if (point_in_convex_poly(cell, cx, cy)) {
                    double w = static_cast<double>(grid.sample_nearest(px, py));
                    sum_w += w;
                    sum_wx += w * cx;
                    sum_wy += w * cy;
                    double dx = cx - sites[i].x;
                    double dy = cy - sites[i].y;
                    stats.total_energy += w * (dx * dx + dy * dy);
                }
            }
        }

        if (sum_w > 1e-9) {
            double nx = sum_wx / sum_w;
            double ny = sum_wy / sum_w;
            if (nx < 0.5) nx = 0.5;
            if (nx > dw - 0.5) nx = dw - 0.5;
            if (ny < 0.5) ny = 0.5;
            if (ny > dh - 0.5) ny = dh - 0.5;

            double dx = nx - sites[i].x;
            double dy = ny - sites[i].y;
            stats.total_displacement += sqrt(dx * dx + dy * dy);
            sites[i] = {nx, ny};
        }
    }

    return stats;
}
