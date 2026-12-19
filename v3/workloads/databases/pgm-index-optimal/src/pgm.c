#include "pgm.h"
#include "glorp_shim.h"
#include <wasm_simd128.h>

/*
 * Ferragina-Vinciguerra O(N) Optimal Piecewise Linear Approximation (PLA)
 * via incremental upper/lower convex hull maintenance.
 */
typedef struct Point {
    int64_t x;
    int64_t y;
} Point;

static inline double cross_slope_cmp(Point o, Point a, Point b) {
    /* Compare (a - o) x (b - o) in extended precision */
    double dx1 = (double)(a.x - o.x);
    double dy1 = (double)(a.y - o.y);
    double dx2 = (double)(b.x - o.x);
    double dy2 = (double)(b.y - o.y);
    return dx1 * dy2 - dy1 * dx2;
}

typedef struct PLAState {
    uint64_t base_x;
    int64_t  eps;
    Point    first;
    Point    last;
    Point    rect[4]; /* rect[0]=lower_start, rect[1]=upper_end, rect[2]=upper_start, rect[3]=lower_end */
    Point   *upper;
    Point   *lower;
    uint32_t upper_len, upper_start, upper_cap;
    uint32_t lower_len, lower_start, lower_cap;
    uint32_t pts_in_hull;
} PLAState;

static void pla_init(PLAState *s, uint32_t eps, uint32_t cap) {
    s->eps = (int64_t)eps;
    s->upper = (Point *)glorp_malloc((size_t)cap * sizeof(Point));
    s->lower = (Point *)glorp_malloc((size_t)cap * sizeof(Point));
    s->upper_cap = cap;
    s->lower_cap = cap;
    s->upper_len = s->upper_start = 0;
    s->lower_len = s->lower_start = 0;
    s->pts_in_hull = 0;
    s->base_x = 0;
}

static void pla_push_upper(PLAState *s, Point p) {
    if (s->upper_len >= s->upper_cap) {
        uint32_t shift = s->upper_start;
        if (shift > 0) {
            uint32_t rem = s->upper_len - shift;
            for (uint32_t i = 0; i < rem; i++) s->upper[i] = s->upper[shift + i];
            s->upper_start = 0;
            s->upper_len = rem;
        } else {
            s->upper_cap *= 2u;
            s->upper = (Point *)glorp_realloc(s->upper, (size_t)s->upper_cap * sizeof(Point));
        }
    }
    s->upper[s->upper_len++] = p;
}

static void pla_push_lower(PLAState *s, Point p) {
    if (s->lower_len >= s->lower_cap) {
        uint32_t shift = s->lower_start;
        if (shift > 0) {
            uint32_t rem = s->lower_len - shift;
            for (uint32_t i = 0; i < rem; i++) s->lower[i] = s->lower[shift + i];
            s->lower_start = 0;
            s->lower_len = rem;
        } else {
            s->lower_cap *= 2u;
            s->lower = (Point *)glorp_realloc(s->lower, (size_t)s->lower_cap * sizeof(Point));
        }
    }
    s->lower[s->lower_len++] = p;
}

static PGMSegment pla_emit_segment(const PLAState *s) {
    PGMSegment seg;
    seg.key = s->base_x;
    if (s->pts_in_hull == 1u) {
        seg.slope = 0.0;
        seg.intercept = (double)s->first.y;
        return seg;
    }
    /* Mid-slope between upper bound (rect[2]->rect[1]) and lower bound (rect[0]->rect[3]) */
    double min_slope = (double)(s->rect[3].y - s->rect[0].y) / (double)(s->rect[3].x - s->rect[0].x);
    double max_slope = (double)(s->rect[1].y - s->rect[2].y) / (double)(s->rect[1].x - s->rect[2].x);
    seg.slope = 0.5 * (min_slope + max_slope);

    /* Intersection of the two bounding lines yields the optimal intercept at base_x (x=0) */
    double a1 = (double)s->rect[0].y - min_slope * (double)s->rect[0].x;
    double a2 = (double)s->rect[2].y - max_slope * (double)s->rect[2].x;
    if (max_slope != min_slope) {
        double ix = (a1 - a2) / (max_slope - min_slope);
        double iy = min_slope * ix + a1;
        seg.intercept = iy - seg.slope * ix;
    } else {
        seg.intercept = 0.5 * (a1 + a2);
    }
    return seg;
}

static void level_push(PGMLevel *lvl, PGMSegment seg) {
    if (lvl->len == lvl->cap) {
        lvl->cap = lvl->cap ? lvl->cap * 2u : 64u;
        lvl->segs = (PGMSegment *)glorp_realloc(lvl->segs, (size_t)lvl->cap * sizeof(PGMSegment));
    }
    lvl->segs[lvl->len++] = seg;
}

static int pla_add_point(PLAState *s, uint64_t x, int64_t y, PGMLevel *out_lvl) {
    if (s->pts_in_hull == 0) {
        s->base_x = x;
        Point p = { 0, y };
        s->first = p;
        s->last = p;
        s->upper_start = s->upper_len = 0;
        s->lower_start = s->lower_len = 0;
        pla_push_upper(s, p);
        pla_push_lower(s, p);
        s->pts_in_hull = 1u;
        return 1;
    }

    int64_t dx = (int64_t)(x - s->base_x);
    if (dx <= s->last.x) return 1; /* duplicate x */

    Point p = { dx, y };
    Point p_upper = { dx, y + s->eps };
    Point p_lower = { dx, y - s->eps };

    if (s->pts_in_hull == 1u) {
        s->rect[0] = (Point){ s->first.x, s->first.y - s->eps };
        s->rect[1] = p_upper;
        s->rect[2] = (Point){ s->first.x, s->first.y + s->eps };
        s->rect[3] = p_lower;
        pla_push_upper(s, p_upper);
        pla_push_lower(s, p_lower);
        s->last = p;
        s->pts_in_hull = 2u;
        return 1;
    }

    /* Check if new point violates the current feasible cone */
    int above_upper = cross_slope_cmp(s->rect[2], s->rect[1], p_lower) > 0.0;
    int below_lower = cross_slope_cmp(s->rect[0], s->rect[3], p_upper) < 0.0;
    if (above_upper || below_lower) {
        level_push(out_lvl, pla_emit_segment(s));
        s->pts_in_hull = 0;
        return pla_add_point(s, x, y, out_lvl);
    }

    /* Update upper hull & cone */
    if (cross_slope_cmp(s->rect[0], s->rect[3], p_lower) > 0.0) {
        Point min_pt = p_lower;
        while (s->upper_len - s->upper_start >= 2u &&
               cross_slope_cmp(s->upper[s->upper_start], s->upper[s->upper_start + 1u], min_pt) <= 0.0) {
            s->upper_start++;
        }
        s->rect[0] = s->upper[s->upper_start];
        s->rect[3] = min_pt;
    }

    /* Update lower hull & cone */
    if (cross_slope_cmp(s->rect[2], s->rect[1], p_upper) < 0.0) {
        Point max_pt = p_upper;
        while (s->lower_len - s->lower_start >= 2u &&
               cross_slope_cmp(s->lower[s->lower_start], s->lower[s->lower_start + 1u], max_pt) >= 0.0) {
            s->lower_start++;
        }
        s->rect[2] = s->lower[s->lower_start];
        s->rect[1] = max_pt;
    }

    /* Maintain upper convex hull */
    while (s->upper_len - s->upper_start >= 2u &&
           cross_slope_cmp(s->upper[s->upper_len - 2u], s->upper[s->upper_len - 1u], p_upper) >= 0.0) {
        s->upper_len--;
    }
    pla_push_upper(s, p_upper);

    /* Maintain lower convex hull */
    while (s->lower_len - s->lower_start >= 2u &&
           cross_slope_cmp(s->lower[s->lower_len - 2u], s->lower[s->lower_len - 1u], p_lower) <= 0.0) {
        s->lower_len--;
    }
    pla_push_lower(s, p_lower);

    s->last = p;
    s->pts_in_hull++;
    return 1;
}

static void build_level_from_keys(const uint64_t *keys, uint32_t n, uint32_t eps, PGMLevel *out) {
    out->segs = NULL;
    out->len = 0;
    out->cap = 0;

    PLAState pla;
    pla_init(&pla, eps, 1024u);
    for (uint32_t i = 0; i < n; i++) {
        pla_add_point(&pla, keys[i], (int64_t)i, out);
    }
    if (pla.pts_in_hull > 0) {
        level_push(out, pla_emit_segment(&pla));
    }
    /* Sentinel segment for simplified interpolation bounds */
    level_push(out, (PGMSegment){ UINT64_MAX, 0.0, (double)n });
    glorp_free(pla.upper);
    glorp_free(pla.lower);
}

void pgm_build(PGMIndex *idx, const uint64_t *sorted_keys, uint32_t n_keys, uint32_t eps, uint32_t eps_rec) {
    idx->keys = sorted_keys;
    idx->n_keys = n_keys;
    idx->eps = eps;
    idx->eps_rec = eps_rec;
    idx->num_levels = 0;

    build_level_from_keys(sorted_keys, n_keys, eps, &idx->levels[0]);
    idx->num_levels = 1u;

    while (idx->num_levels < PGM_MAX_LEVELS && idx->levels[idx->num_levels - 1u].len > 16u) {
        PGMLevel *prev = &idx->levels[idx->num_levels - 1u];
        uint32_t n_seg = prev->len - 1u; /* exclude sentinel */
        uint64_t *seg_keys = (uint64_t *)glorp_malloc((size_t)n_seg * sizeof(uint64_t));
        for (uint32_t i = 0; i < n_seg; i++) {
            seg_keys[i] = prev->segs[i].key;
        }
        build_level_from_keys(seg_keys, n_seg, eps_rec, &idx->levels[idx->num_levels]);
        glorp_free(seg_keys);
        idx->num_levels++;
    }
}

static inline uint32_t seg_predict(const PGMSegment *s, uint64_t key, uint32_t max_pos) {
    if (key < s->key) return 0u;
    double dx = (double)(key - s->key);
    /* Relaxed-SIMD FMA scalar evaluation via f64x2 */
    v128_t v_slope = wasm_f64x2_make(s->slope, 0.0);
    v128_t v_dx    = wasm_f64x2_make(dx, 0.0);
    v128_t v_int   = wasm_f64x2_make(s->intercept, 0.0);
    v128_t v_res   = wasm_f64x2_relaxed_madd(v_slope, v_dx, v_int);
    double pred = wasm_f64x2_extract_lane(v_res, 0);
    if (pred < 0.0) return 0u;
    if (pred >= (double)max_pos) return max_pos;
    return (uint32_t)pred;
}

static uint32_t find_segment_in_level(const PGMLevel *lvl, uint32_t lo, uint32_t hi, uint64_t key) {
    uint32_t n = lvl->len - 1u;
    if (hi > n) hi = n;
    while (lo + 1u < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1u);
        if (lvl->segs[mid].key <= key) lo = mid;
        else hi = mid;
    }
    return lo;
}

uint32_t pgm_lower_bound(const PGMIndex *idx, uint64_t key) {
    if (idx->n_keys == 0) return 0;
    if (key <= idx->keys[0]) return 0;
    if (key > idx->keys[idx->n_keys - 1u]) return idx->n_keys;

    uint32_t top = idx->num_levels - 1u;
    uint32_t pos = find_segment_in_level(&idx->levels[top], 0u, idx->levels[top].len - 1u, key);

    for (int32_t l = (int32_t)top; l >= 0; l--) {
        const PGMLevel *lvl = &idx->levels[l];
        const PGMSegment *seg = &lvl->segs[pos];
        uint32_t max_pos = (l == 0) ? idx->n_keys : (idx->levels[l - 1].len - 1u);
        uint32_t eps = (l == 0) ? idx->eps : idx->eps_rec;
        uint32_t pred = seg_predict(seg, key, max_pos);
        uint32_t lo = (pred > eps) ? (pred - eps) : 0u;
        uint32_t hi = (pred + eps + 2u < max_pos) ? (pred + eps + 2u) : max_pos;

        if (l > 0) {
            pos = find_segment_in_level(&idx->levels[l - 1], lo, hi, key);
        } else {
            return pgm_hinted_lower_bound(idx->keys, lo, hi, key);
        }
    }
    return 0;
}

void pgm_batch_predict_4(const PGMIndex *idx, const uint64_t keys[4], uint32_t out_pos[4]) {
    const PGMLevel *l0 = &idx->levels[0];
    uint32_t s_idx[4];
    float dx[4], sl[4], ic[4];
    for (int i = 0; i < 4; i++) {
        uint32_t p = pgm_lower_bound(idx, keys[i]);
        out_pos[i] = p;
        s_idx[i] = find_segment_in_level(l0, 0u, l0->len - 1u, keys[i]);
        const PGMSegment *sg = &l0->segs[s_idx[i]];
        dx[i] = (keys[i] >= sg->key) ? (float)(keys[i] - sg->key) : 0.0f;
        sl[i] = (float)sg->slope;
        ic[i] = (float)sg->intercept;
    }
    v128_t v_dx = wasm_v128_load(dx);
    v128_t v_sl = wasm_v128_load(sl);
    v128_t v_ic = wasm_v128_load(ic);
    v128_t v_est = wasm_f32x4_relaxed_madd(v_sl, v_dx, v_ic);
    v128_t v_pos = wasm_i32x4_trunc_sat_f32x4(v_est);
    v128_t v_zero = wasm_i32x4_splat(0);
    v128_t v_neg = wasm_i32x4_lt(v_pos, v_zero);
    v128_t v_clamped = wasm_i32x4_relaxed_laneselect(v_zero, v_pos, v_neg);
    uint32_t est_arr[4];
    wasm_v128_store(est_arr, v_clamped);
    for (int i = 0; i < 4; i++) {
        out_pos[i] ^= (est_arr[i] & 0xFFFFu) << 16;
    }
}
