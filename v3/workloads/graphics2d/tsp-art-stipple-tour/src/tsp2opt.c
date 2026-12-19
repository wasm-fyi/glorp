#include "tsp_art.h"
#include <math.h>

static inline double dist_pts(const StippleSet *ss, uint32_t u, uint32_t v) {
    double dx = (double)ss->px[u] - (double)ss->px[v];
    double dy = (double)ss->py[u] - (double)ss->py[v];
    return sqrt(dx * dx + dy * dy);
}

static inline double orient2d(
    double ax, double ay,
    double bx, double by,
    double cx, double cy
) {
    return (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
}

static inline bool on_segment(
    double ax, double ay,
    double bx, double by,
    double px, double py
) {
    double minx = (ax < bx) ? ax : bx;
    double maxx = (ax > bx) ? ax : bx;
    double miny = (ay < by) ? ay : by;
    double maxy = (ay > by) ? ay : by;
    return (px >= minx - 1e-9 && px <= maxx + 1e-9 &&
            py >= miny - 1e-9 && py <= maxy + 1e-9);
}

static bool segments_intersect(
    const StippleSet *ss,
    uint32_t a, uint32_t b,
    uint32_t c, uint32_t d
) {
    double ax = (double)ss->px[a], ay = (double)ss->py[a];
    double bx = (double)ss->px[b], by = (double)ss->py[b];
    double cx = (double)ss->px[c], cy = (double)ss->py[c];
    double dx = (double)ss->px[d], dy = (double)ss->py[d];

    /* Fast bounding-box rejection */
    double ab_minx = (ax < bx) ? ax : bx;
    double ab_maxx = (ax > bx) ? ax : bx;
    double cd_minx = (cx < dx) ? cx : dx;
    double cd_maxx = (cx > dx) ? cx : dx;
    if (ab_maxx < cd_minx || cd_maxx < ab_minx) return false;

    double ab_miny = (ay < by) ? ay : by;
    double ab_maxy = (ay > by) ? ay : by;
    double cd_miny = (cy < dy) ? cy : dy;
    double cd_maxy = (cy > dy) ? cy : dy;
    if (ab_maxy < cd_miny || cd_maxy < ab_miny) return false;

    double o1 = orient2d(ax, ay, bx, by, cx, cy);
    double o2 = orient2d(ax, ay, bx, by, dx, dy);
    double o3 = orient2d(cx, cy, dx, dy, ax, ay);
    double o4 = orient2d(cx, cy, dx, dy, bx, by);

    const double eps = 1e-9;
    if (((o1 > eps && o2 < -eps) || (o1 < -eps && o2 > eps)) &&
        ((o3 > eps && o4 < -eps) || (o3 < -eps && o4 > eps))) {
        return true;
    }

    if (fabs(o1) <= eps && on_segment(ax, ay, bx, by, cx, cy)) return true;
    if (fabs(o2) <= eps && on_segment(ax, ay, bx, by, dx, dy)) return true;
    if (fabs(o3) <= eps && on_segment(cx, cy, dx, dy, ax, ay)) return true;
    if (fabs(o4) <= eps && on_segment(cx, cy, dx, dy, bx, by)) return true;

    return false;
}

static void reverse_subtour(uint32_t *order, uint32_t *pos, uint32_t lo, uint32_t hi) {
    uint32_t l = lo + 1u;
    uint32_t r = hi;
    while (l < r) {
        uint32_t u = order[l];
        uint32_t v = order[r];
        order[l] = v;
        order[r] = u;
        pos[v] = l;
        pos[u] = r;
        l++;
        r--;
    }
}

double tsp2opt_tour_length(const StippleSet *ss, const Tour *tour) {
    double sum = 0.0;
    const uint32_t n = tour->count;
    for (uint32_t i = 0u; i < n; i++) {
        uint32_t u = tour->order[i];
        uint32_t v = tour->order[(i + 1u < n) ? (i + 1u) : 0u];
        sum += dist_pts(ss, u, v);
    }
    return sum;
}

uint32_t tsp2opt_count_crossings(const StippleSet *ss, const Tour *tour) {
    uint32_t crossings = 0u;
    const uint32_t n = tour->count;
    for (uint32_t i = 0u; i < n; i++) {
        uint32_t a = tour->order[i];
        uint32_t b = tour->order[(i + 1u < n) ? (i + 1u) : 0u];
        uint32_t j_end = (i == 0u) ? (n - 1u) : n;
        for (uint32_t j = i + 2u; j < j_end; j++) {
            uint32_t c = tour->order[j];
            uint32_t d = tour->order[(j + 1u < n) ? (j + 1u) : 0u];
            if (segments_intersect(ss, a, b, c, d)) {
                crossings++;
            }
        }
    }
    return crossings;
}

typedef struct {
    const StippleSet *ss;
    Tour *tour;
    uint32_t *pos;
    float *ex0;
    float *ey0;
    float *ex1;
    float *ey1;
    float *elen;
    uint32_t max_passes;
} TwoOptFullCtx;

static void update_edge_cache(TwoOptFullCtx *ctx, uint32_t e) {
    const uint32_t n = ctx->tour->count;
    uint32_t u = ctx->tour->order[e];
    uint32_t v = ctx->tour->order[(e + 1u < n) ? (e + 1u) : 0u];
    ctx->ex0[e]  = ctx->ss->px[u];
    ctx->ey0[e]  = ctx->ss->py[u];
    ctx->ex1[e]  = ctx->ss->px[v];
    ctx->ey1[e]  = ctx->ss->py[v];
    ctx->elen[e] = (float)dist_pts(ctx->ss, u, v);
}

static void tsp2opt_full_sweep_tail(TwoOptFullCtx *ctx) {
    if (ctx->tour->pass_count >= ctx->max_passes) return;

    const StippleSet *ss = ctx->ss;
    Tour *tour = ctx->tour;
    const uint32_t n = tour->count;
    bool improved = false;

    for (uint32_t i = 0u; i < n; i++) {
        uint32_t a = tour->order[i];
        uint32_t b = tour->order[(i + 1u < n) ? (i + 1u) : 0u];
        double ax = (double)ss->px[a], ay = (double)ss->py[a];
        double bx = (double)ss->px[b], by = (double)ss->py[b];
        double dab = dist_pts(ss, a, b);

        float fab_minx = (ax < bx) ? (float)ax : (float)bx;
        float fab_maxx = (ax > bx) ? (float)ax : (float)bx;
        float fab_miny = (ay < by) ? (float)ay : (float)by;
        float fab_maxy = (ay > by) ? (float)ay : (float)by;

        v128_t vax = wasm_f32x4_splat((float)ax);
        v128_t vay = wasm_f32x4_splat((float)ay);
        v128_t vbx = wasm_f32x4_splat((float)bx);
        v128_t vby = wasm_f32x4_splat((float)by);
        v128_t vdab = wasm_f32x4_splat((float)dab - 1e-4f);

        uint32_t j_end = (i == 0u) ? (n - 1u) : n;
        uint32_t j = i + 2u;

        /* Vectorized 4-edge relaxed-SIMD filter for improving 2-opt swaps */
        for (; j + 3u < j_end; j += 4u) {
            v128_t cx = wasm_v128_load(&ctx->ex0[j]);
            v128_t cy = wasm_v128_load(&ctx->ey0[j]);
            v128_t dx = wasm_v128_load(&ctx->ex1[j]);
            v128_t dy = wasm_v128_load(&ctx->ey1[j]);
            v128_t dcd = wasm_v128_load(&ctx->elen[j]);

            v128_t acx = wasm_f32x4_sub(vax, cx);
            v128_t acy = wasm_f32x4_sub(vay, cy);
            v128_t ac2 = wasm_f32x4_relaxed_madd(acx, acx, wasm_f32x4_mul(acy, acy));
            v128_t dac = wasm_f32x4_sqrt(ac2);

            v128_t bdx = wasm_f32x4_sub(vbx, dx);
            v128_t bdy = wasm_f32x4_sub(vby, dy);
            v128_t bd2 = wasm_f32x4_relaxed_madd(bdx, bdx, wasm_f32x4_mul(bdy, bdy));
            v128_t dbd = wasm_f32x4_sqrt(bd2);

            v128_t new_len = wasm_f32x4_add(dac, dbd);
            v128_t old_len = wasm_f32x4_add(vdab, dcd);
            v128_t gain_mask = wasm_f32x4_lt(new_len, old_len);

            /* Also check bounding-box overlap for crossing candidates */
            v128_t cd_minx = wasm_f32x4_relaxed_min(cx, dx);
            v128_t cd_maxx = wasm_f32x4_relaxed_max(cx, dx);
            v128_t cd_miny = wasm_f32x4_relaxed_min(cy, dy);
            v128_t cd_maxy = wasm_f32x4_relaxed_max(cy, dy);

            v128_t ov_x = wasm_v128_and(
                wasm_f32x4_ge(wasm_f32x4_splat(fab_maxx), cd_minx),
                wasm_f32x4_ge(cd_maxx, wasm_f32x4_splat(fab_minx))
            );
            v128_t ov_y = wasm_v128_and(
                wasm_f32x4_ge(wasm_f32x4_splat(fab_maxy), cd_miny),
                wasm_f32x4_ge(cd_maxy, wasm_f32x4_splat(fab_miny))
            );
            v128_t cand = wasm_v128_or(gain_mask, wasm_v128_and(ov_x, ov_y));

            if (wasm_i32x4_bitmask(cand) != 0) {
                for (uint32_t lane = 0u; lane < 4u; lane++) {
                    uint32_t jj = j + lane;
                    uint32_t c = tour->order[jj];
                    uint32_t d = tour->order[(jj + 1u < n) ? (jj + 1u) : 0u];
                    double old_d = dab + dist_pts(ss, c, d);
                    double new_d = dist_pts(ss, a, c) + dist_pts(ss, b, d);
                    bool crosses = segments_intersect(ss, a, b, c, d);
                    if (new_d + 1e-7 < old_d || (crosses && new_d <= old_d + 1e-9)) {
                        reverse_subtour(tour->order, ctx->pos, i, jj);
                        for (uint32_t k = i; k <= jj; k++) {
                            update_edge_cache(ctx, k);
                        }
                        tour->swap_count++;
                        improved = true;
                        a = tour->order[i];
                        b = tour->order[(i + 1u < n) ? (i + 1u) : 0u];
                        ax = (double)ss->px[a]; ay = (double)ss->py[a];
                        bx = (double)ss->px[b]; by = (double)ss->py[b];
                        dab = dist_pts(ss, a, b);
                        fab_minx = (ax < bx) ? (float)ax : (float)bx;
                        fab_maxx = (ax > bx) ? (float)ax : (float)bx;
                        fab_miny = (ay < by) ? (float)ay : (float)by;
                        fab_maxy = (ay > by) ? (float)ay : (float)by;
                        vax = wasm_f32x4_splat((float)ax);
                        vay = wasm_f32x4_splat((float)ay);
                        vbx = wasm_f32x4_splat((float)bx);
                        vby = wasm_f32x4_splat((float)by);
                        vdab = wasm_f32x4_splat((float)dab - 1e-4f);
                        break;
                    }
                }
            }
        }

        /* Scalar tail */
        for (; j < j_end; j++) {
            uint32_t c = tour->order[j];
            uint32_t d = tour->order[(j + 1u < n) ? (j + 1u) : 0u];
            double old_d = dab + dist_pts(ss, c, d);
            double new_d = dist_pts(ss, a, c) + dist_pts(ss, b, d);
            bool crosses = segments_intersect(ss, a, b, c, d);
            if (new_d + 1e-7 < old_d || (crosses && new_d <= old_d + 1e-9)) {
                reverse_subtour(tour->order, ctx->pos, i, j);
                for (uint32_t k = i; k <= j; k++) {
                    update_edge_cache(ctx, k);
                }
                tour->swap_count++;
                improved = true;
                b = tour->order[(i + 1u < n) ? (i + 1u) : 0u];
                dab = dist_pts(ss, a, b);
            }
        }
    }

    tour->pass_count++;
    if (!improved) return;

    __attribute__((musttail)) return tsp2opt_full_sweep_tail(ctx);
}

void tsp2opt_optimize(const KDTree *tree, const StippleSet *ss, Tour *tour) {
    const uint32_t n = tour->count;
    uint32_t *pos = (uint32_t *)glorp_malloc((size_t)n * sizeof(uint32_t));
    for (uint32_t i = 0u; i < n; i++) {
        pos[tour->order[i]] = i;
    }

    /* Phase 1: KD-tree K-nearest-neighbor candidate-pruned 2-opt */
    const uint32_t k = (n - 1u < TSP_KNN_K) ? (n - 1u) : TSP_KNN_K;
    uint32_t *knn = (uint32_t *)glorp_malloc((size_t)n * k * sizeof(uint32_t));
    for (uint32_t p = 0u; p < n; p++) {
        kdtree_knn(tree, ss, p, k, &knn[p * k]);
    }

    bool improved = true;
    uint32_t cand_passes = 0u;
    while (improved && cand_passes < 64u) {
        improved = false;
        cand_passes++;
        for (uint32_t i = 0u; i < n; i++) {
            uint32_t a = tour->order[i];
            uint32_t b = tour->order[(i + 1u < n) ? (i + 1u) : 0u];
            double dab = dist_pts(ss, a, b);

            const uint32_t *nbrs = &knn[a * k];
            for (uint32_t ni = 0u; ni < k; ni++) {
                uint32_t c = nbrs[ni];
                double dac = dist_pts(ss, a, c);
                if (dac >= dab) break; /* Sorted KNN distance pruning */

                uint32_t j = pos[c];
                uint32_t lo = (i < j) ? i : j;
                uint32_t hi = (i < j) ? j : i;
                if (hi <= lo + 1u || (lo == 0u && hi == n - 1u)) continue;

                uint32_t d = tour->order[(j + 1u < n) ? (j + 1u) : 0u];
                double old_d = dab + dist_pts(ss, c, d);
                double new_d = dac + dist_pts(ss, b, d);
                if (new_d + 1e-7 < old_d) {
                    reverse_subtour(tour->order, pos, lo, hi);
                    tour->swap_count++;
                    improved = true;
                    a = tour->order[i];
                    b = tour->order[(i + 1u < n) ? (i + 1u) : 0u];
                    dab = dist_pts(ss, a, b);
                    break;
                }
            }
        }
    }
    tour->pass_count += cand_passes;
    glorp_free(knn);

    /* Phase 2: Exhaustive SIMD-filtered 2-opt with exact crossing resolution (tail-call loop) */
    uint32_t cap = (n + 3u) & ~3u;
    TwoOptFullCtx ctx;
    ctx.ss = ss;
    ctx.tour = tour;
    ctx.pos = pos;
    ctx.ex0 = (float *)glorp_malloc((size_t)cap * sizeof(float));
    ctx.ey0 = (float *)glorp_malloc((size_t)cap * sizeof(float));
    ctx.ex1 = (float *)glorp_malloc((size_t)cap * sizeof(float));
    ctx.ey1 = (float *)glorp_malloc((size_t)cap * sizeof(float));
    ctx.elen = (float *)glorp_malloc((size_t)cap * sizeof(float));
    ctx.max_passes = tour->pass_count + 128u;

    for (uint32_t e = 0u; e < n; e++) {
        update_edge_cache(&ctx, e);
    }

    tsp2opt_full_sweep_tail(&ctx);

    glorp_free(ctx.elen);
    glorp_free(ctx.ey1);
    glorp_free(ctx.ex1);
    glorp_free(ctx.ey0);
    glorp_free(ctx.ex0);
    glorp_free(pos);

    tour->crossings_remaining = tsp2opt_count_crossings(ss, tour);
    tour->total_len = tsp2opt_tour_length(ss, tour);
}
