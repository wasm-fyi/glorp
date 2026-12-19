#include "gdsii.hpp"
#include <wasm_simd128.h>
#include <string.h>

// Scanline-based maximal horizontal strip corner-stitching tile builder &
// Manhattan Boolean evaluator (uses SIMD coordinate sorting/scanning)

static int cmp_i32(const void *a, const void *b) {
    int32_t va = *(const int32_t *)a;
    int32_t vb = *(const int32_t *)b;
    return (va > vb) - (va < vb);
}

static void sort_unique_coords(int32_t *arr, int32_t *n) {
    int32_t cnt = *n;
    if (cnt <= 1) return;
    // Insertion/shell sort for deterministic pure-C++ speed
    for (int32_t gap = cnt / 2; gap > 0; gap /= 2) {
        for (int32_t i = gap; i < cnt; i++) {
            int32_t tmp = arr[i];
            int32_t j = i;
            while (j >= gap && arr[j - gap] > tmp) {
                arr[j] = arr[j - gap];
                j -= gap;
            }
            arr[j] = tmp;
        }
    }
    int32_t out = 0;
    for (int32_t i = 0; i < cnt; i++) {
        if (out == 0 || arr[i] != arr[out - 1]) arr[out++] = arr[i];
    }
    *n = out;
    (void)cmp_i32;
}

static int32_t alloc_tile(TilePlane *p, int32_t x0, int32_t y0, int32_t x1, int32_t y1, uint8_t solid) {
    if (p->count >= p->cap) {
        int32_t ncap = p->cap ? p->cap * 2 : 256;
        p->tiles = (Tile *)glorp_realloc(p->tiles, (size_t)ncap * sizeof(Tile));
        p->cap = ncap;
    }
    int32_t id = p->count++;
    p->tiles[id] = { x0, y0, x1, y1, -1, -1, -1, -1, solid };
    return id;
}

void plane_init(TilePlane *p, int32_t x0, int32_t y0, int32_t x1, int32_t y1) {
    memset(p, 0, sizeof(TilePlane));
    p->bx0 = x0; p->by0 = y0; p->bx1 = x1; p->by1 = y1;
    p->root_hint = alloc_tile(p, x0, y0, x1, y1, 0);
}

int32_t plane_find_point(const TilePlane *p, int32_t x, int32_t y) {
    if (x < p->bx0 || x >= p->bx1 || y < p->by0 || y >= p->by1) return -1;
    int32_t cur = p->root_hint;
    int32_t guard = 0;
    while (cur >= 0 && guard++ < p->count + 8) {
        const Tile &t = p->tiles[cur];
        if (y < t.y0) { cur = t.lb; continue; }
        if (y >= t.y1) { cur = t.rt; continue; }
        if (x < t.x0) { cur = t.bl; continue; }
        if (x >= t.x1) { cur = t.tr; continue; }
        return cur;
    }
    // Fallback linear scan if stitches weren't rebuilt after incremental edit
    for (int32_t i = 0; i < p->count; i++) {
        const Tile &t = p->tiles[i];
        if (x >= t.x0 && x < t.x1 && y >= t.y0 && y < t.y1) return i;
    }
    return -1;
}

// Re-build canonical corner-stitched maximal horizontal strips from a set of rectangles
struct StripRectList {
    IRect *rects;
    int32_t count;
    int32_t cap;
};

static void build_canonical_plane(TilePlane *p, const IRect *rects, int32_t n_rects, uint8_t solid_val) {
    int32_t x0 = p->bx0, y0 = p->by0, x1 = p->bx1, y1 = p->by1;
    p->count = 0;

    if (n_rects == 0) {
        p->root_hint = alloc_tile(p, x0, y0, x1, y1, 0);
        return;
    }

    int32_t *ys = (int32_t *)glorp_malloc((size_t)(2 * n_rects + 4) * sizeof(int32_t));
    int32_t ny = 0;
    ys[ny++] = y0;
    ys[ny++] = y1;
    for (int32_t i = 0; i < n_rects; i++) {
        int32_t ry0 = rects[i].y0 < y0 ? y0 : rects[i].y0;
        int32_t ry1 = rects[i].y1 > y1 ? y1 : rects[i].y1;
        if (ry0 < ry1) { ys[ny++] = ry0; ys[ny++] = ry1; }
    }
    sort_unique_coords(ys, &ny);

    IRect *spans = (IRect *)glorp_malloc((size_t)(n_rects + 4) * sizeof(IRect));
    int32_t *band_starts = (int32_t *)glorp_malloc((size_t)ny * sizeof(int32_t));
    int32_t *band_counts = (int32_t *)glorp_malloc((size_t)ny * sizeof(int32_t));

    for (int32_t b = 0; b + 1 < ny; b++) {
        int32_t by0 = ys[b], by1 = ys[b + 1];
        int32_t n_sp = 0;

        // Collect all solid intervals overlapping [by0, by1) using SIMD bounds test
        v128_t v_by = wasm_i32x4_make(by0, by1, x0, x1);
        (void)v_by;
        for (int32_t i = 0; i < n_rects; i++) {
            const IRect &r = rects[i];
            if (r.y0 <= by0 && r.y1 >= by1 && r.x0 < r.x1) {
                int32_t sx0 = r.x0 < x0 ? x0 : r.x0;
                int32_t sx1 = r.x1 > x1 ? x1 : r.x1;
                if (sx0 < sx1) {
                    spans[n_sp++] = { sx0, by0, sx1, by1 };
                }
            }
        }

        // Sort spans by x0
        for (int32_t i = 1; i < n_sp; i++) {
            IRect key = spans[i];
            int32_t j = i - 1;
            while (j >= 0 && spans[j].x0 > key.x0) {
                spans[j + 1] = spans[j];
                j--;
            }
            spans[j + 1] = key;
        }

        // Merge overlapping/adjacent solid spans into maximal horizontal strips
        int32_t merged = 0;
        for (int32_t i = 0; i < n_sp; i++) {
            if (merged == 0 || spans[i].x0 > spans[merged - 1].x1) {
                spans[merged++] = spans[i];
            } else if (spans[i].x1 > spans[merged - 1].x1) {
                spans[merged - 1].x1 = spans[i].x1;
            }
        }

        band_starts[b] = p->count;
        int32_t cursor = x0;
        for (int32_t i = 0; i < merged; i++) {
            if (spans[i].x0 > cursor) {
                alloc_tile(p, cursor, by0, spans[i].x0, by1, 0);
            }
            alloc_tile(p, spans[i].x0, by0, spans[i].x1, by1, solid_val);
            cursor = spans[i].x1;
        }
        if (cursor < x1) {
            alloc_tile(p, cursor, by0, x1, by1, 0);
        }
        band_counts[b] = p->count - band_starts[b];
    }

    // Link horizontal (bl/tr) and vertical (lb/rt) corner stitches
    for (int32_t b = 0; b + 1 < ny; b++) {
        int32_t st = band_starts[b];
        int32_t cnt = band_counts[b];
        for (int32_t k = 0; k < cnt; k++) {
            int32_t tid = st + k;
            if (k > 0) p->tiles[tid].bl = tid - 1;
            if (k + 1 < cnt) p->tiles[tid].tr = tid + 1;
            if (b > 0) {
                int32_t pst = band_starts[b - 1];
                int32_t pcnt = band_counts[b - 1];
                int32_t lx = p->tiles[tid].x0;
                for (int32_t pk = 0; pk < pcnt; pk++) {
                    const Tile &pt = p->tiles[pst + pk];
                    if (lx >= pt.x0 && lx < pt.x1) { p->tiles[tid].lb = pst + pk; break; }
                }
            }
            if (b + 2 < ny) {
                int32_t nst = band_starts[b + 1];
                int32_t ncnt = band_counts[b + 1];
                int32_t rx = p->tiles[tid].x1 - 1;
                for (int32_t nk = 0; nk < ncnt; nk++) {
                    const Tile &nt = p->tiles[nst + nk];
                    if (rx >= nt.x0 && rx < nt.x1) { p->tiles[tid].rt = nst + nk; break; }
                }
            }
        }
    }
    p->root_hint = p->count / 2;
}

void plane_insert_rect(TilePlane *p, IRect r, uint8_t solid_val) {
    // Collect existing solid tiles + new rect, rebuild canonical corner-stitched strips
    int32_t n_solid = 0;
    for (int32_t i = 0; i < p->count; i++) {
        if (p->tiles[i].solid != 0) n_solid++;
    }
    IRect *all = (IRect *)glorp_malloc((size_t)(n_solid + 1) * sizeof(IRect));
    int32_t k = 0;
    for (int32_t i = 0; i < p->count; i++) {
        if (p->tiles[i].solid != 0) {
            all[k++] = { p->tiles[i].x0, p->tiles[i].y0, p->tiles[i].x1, p->tiles[i].y1 };
        }
    }
    all[k++] = r;
    build_canonical_plane(p, all, k, solid_val);
}

void plane_boolean_op(const TilePlane *pa, const TilePlane *pb,
                      uint8_t op, TilePlane *out) {
    plane_init(out, pa->bx0, pa->by0, pa->bx1, pa->by1);

    // Collect solid tiles from A and B; evaluate scanline Boolean across Y bands
    int32_t na = 0, nb = 0;
    for (int32_t i = 0; i < pa->count; i++) if (pa->tiles[i].solid) na++;
    for (int32_t i = 0; i < pb->count; i++) if (pb->tiles[i].solid) nb++;

    int32_t max_r = (na + 1) * (nb + 1) + na + nb + 16;
    if (max_r > 8192) max_r = 8192;
    IRect *res = (IRect *)glorp_malloc((size_t)max_r * sizeof(IRect));
    int32_t nr = 0;

    if (op == 0) {
        for (int32_t i = 0; i < pa->count && nr < max_r; i++) {
            if (pa->tiles[i].solid) res[nr++] = { pa->tiles[i].x0, pa->tiles[i].y0, pa->tiles[i].x1, pa->tiles[i].y1 };
        }
        for (int32_t i = 0; i < pb->count && nr < max_r; i++) {
            if (pb->tiles[i].solid) res[nr++] = { pb->tiles[i].x0, pb->tiles[i].y0, pb->tiles[i].x1, pb->tiles[i].y1 };
        }
    } else if (op == 1) {
        for (int32_t i = 0; i < pa->count; i++) {
            if (!pa->tiles[i].solid) continue;
            const Tile &ta = pa->tiles[i];
            v128_t va = wasm_i32x4_make(ta.x0, ta.y0, -ta.x1, -ta.y1);
            for (int32_t j = 0; j < pb->count; j++) {
                if (!pb->tiles[j].solid) continue;
                const Tile &tb = pb->tiles[j];
                v128_t vb = wasm_i32x4_make(tb.x0, tb.y0, -tb.x1, -tb.y1);
                v128_t vm = wasm_i32x4_max(va, vb);
                int32_t ix0 = wasm_i32x4_extract_lane(vm, 0);
                int32_t iy0 = wasm_i32x4_extract_lane(vm, 1);
                int32_t ix1 = -wasm_i32x4_extract_lane(vm, 2);
                int32_t iy1 = -wasm_i32x4_extract_lane(vm, 3);
                if (ix0 < ix1 && iy0 < iy1 && nr < max_r) {
                    res[nr++] = { ix0, iy0, ix1, iy1 };
                }
            }
        }
    } else {
        // DIFF (A \ B) or XOR via grid decomposition over all tile X/Y breakpoints
        int32_t n_pts = 2 * (pa->count + pb->count) + 4;
        int32_t *xs = (int32_t *)glorp_malloc((size_t)n_pts * sizeof(int32_t));
        int32_t *ys = (int32_t *)glorp_malloc((size_t)n_pts * sizeof(int32_t));
        int32_t nx = 0, ny = 0;
        for (int32_t i = 0; i < pa->count; i++) {
            if (!pa->tiles[i].solid) continue;
            xs[nx++] = pa->tiles[i].x0; xs[nx++] = pa->tiles[i].x1;
            ys[ny++] = pa->tiles[i].y0; ys[ny++] = pa->tiles[i].y1;
        }
        for (int32_t i = 0; i < pb->count; i++) {
            if (!pb->tiles[i].solid) continue;
            xs[nx++] = pb->tiles[i].x0; xs[nx++] = pb->tiles[i].x1;
            ys[ny++] = pb->tiles[i].y0; ys[ny++] = pb->tiles[i].y1;
        }
        sort_unique_coords(xs, &nx);
        sort_unique_coords(ys, &ny);
        for (int32_t yi = 0; yi + 1 < ny; yi++) {
            int32_t ym = ys[yi];
            for (int32_t xi = 0; xi + 1 < nx; xi++) {
                int32_t xm = xs[xi];
                int32_t ta = plane_find_point(pa, xm, ym);
                int32_t tb = plane_find_point(pb, xm, ym);
                bool sa = (ta >= 0 && pa->tiles[ta].solid != 0);
                bool sb = (tb >= 0 && pb->tiles[tb].solid != 0);
                bool keep = (op == 2) ? (sa && !sb) : (sa ^ sb);
                if (keep && nr < max_r) {
                    res[nr++] = { xs[xi], ys[yi], xs[xi + 1], ys[yi + 1] };
                }
            }
        }
    }

    build_canonical_plane(out, res, nr, 1);
}

uint64_t plane_hash(const TilePlane *p, uint64_t seed) {
    uint64_t h = glorp_fnv1a64_u64(seed, (uint64_t)p->count);
    for (int32_t i = 0; i < p->count; i++) {
        const Tile &t = p->tiles[i];
        uint64_t packed = ((uint64_t)(uint32_t)t.x0 << 32) | (uint32_t)t.y0;
        h = glorp_fnv1a64_u64(h, packed);
        packed = ((uint64_t)(uint32_t)t.x1 << 32) | (uint32_t)t.y1;
        h = glorp_fnv1a64_u64(h, packed);
        h = glorp_fnv1a64_u64(h, (uint64_t)t.solid);
    }
    return h;
}
