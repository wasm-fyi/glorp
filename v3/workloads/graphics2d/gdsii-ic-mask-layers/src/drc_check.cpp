#include "gdsii.hpp"
#include <wasm_simd128.h>
#include <string.h>

static void push_violation(DrcReport *rep, uint8_t kind, uint8_t layer,
                           int32_t x0, int32_t y0, int32_t x1, int32_t y1,
                           int32_t measured, int32_t required) {
    if (rep->count >= rep->cap) {
        int32_t ncap = rep->cap ? rep->cap * 2 : 64;
        rep->items = (DrcViolation *)glorp_realloc(rep->items, (size_t)ncap * sizeof(DrcViolation));
        rep->cap = ncap;
    }
    rep->items[rep->count++] = { kind, layer, x0, y0, x1, y1, measured, required };
}

void run_drc_checks(const TilePlane planes[LAYER_COUNT], DrcReport *rep) {
    memset(rep, 0, sizeof(DrcReport));

    static const int32_t min_width[LAYER_COUNT] = { 20, 16, 16, 12, 20 };
    static const int32_t min_space[LAYER_COUNT] = { 20, 18, 14, 14, 20 };

    for (uint8_t l = 0; l < LAYER_COUNT; l++) {
        const TilePlane &p = planes[l];
        int32_t mw = min_width[l];
        int32_t ms = min_space[l];

        for (int32_t i = 0; i < p.count; i++) {
            const Tile &t = p.tiles[i];
            int32_t w = t.x1 - t.x0;
            int32_t h = t.y1 - t.y0;
            if (t.solid != 0) {
                rep->total_solid_area += (uint64_t)w * (uint64_t)h;
                rep->total_perimeter += (uint64_t)(2 * (w + h));

                // 1. Min-width check on horizontal strip and adjacent vertical continuity
                if (w < mw) {
                    push_violation(rep, DRC_MIN_WIDTH, l, t.x0, t.y0, t.x1, t.y1, w, mw);
                }
                if (h < mw) {
                    // Check if merged vertically with touching solid neighbor above/below
                    int32_t below = plane_find_point(&p, t.x0, t.y0 - 1);
                    int32_t above = plane_find_point(&p, t.x0, t.y1);
                    bool cont_below = (below >= 0 && p.tiles[below].solid != 0);
                    bool cont_above = (above >= 0 && p.tiles[above].solid != 0);
                    if (!cont_below && !cont_above) {
                        push_violation(rep, DRC_MIN_WIDTH, l, t.x0, t.y0, t.x1, t.y1, h, mw);
                    }
                }
            } else {
                // 2. Min-spacing check: space tile bounded on both left and right by solid tiles
                if (t.x0 > p.bx0 && t.x1 < p.bx1 && w < ms) {
                    if (t.bl >= 0 && t.tr >= 0 && p.tiles[t.bl].solid && p.tiles[t.tr].solid) {
                        push_violation(rep, DRC_MIN_SPACE, l, t.x0, t.y0, t.x1, t.y1, w, ms);
                    }
                }
            }
        }
    }

    // 3. VIA1 enclosure rule inside M1 and M2 using corner-stitch point queries + relaxed-SIMD check
    const TilePlane &vias = planes[LAYER_VIA1];
    const TilePlane &m1 = planes[LAYER_M1];
    const TilePlane &m2 = planes[LAYER_M2];
    const int32_t enc_req = 4;

    for (int32_t i = 0; i < vias.count; i++) {
        const Tile &v = vias.tiles[i];
        if (v.solid == 0) continue;

        int32_t cx = (v.x0 + v.x1) / 2;
        int32_t cy = (v.y0 + v.y1) / 2;
        int32_t t1 = plane_find_point(&m1, cx, cy);
        int32_t t2 = plane_find_point(&m2, cx, cy);

        if (t1 < 0 || m1.tiles[t1].solid == 0) {
            push_violation(rep, DRC_VIA_ENCLOSURE, LAYER_VIA1, v.x0, v.y0, v.x1, v.y1, 0, enc_req);
        } else {
            const Tile &m = m1.tiles[t1];
            v128_t vm = wasm_i32x4_make(v.x0 - m.x0, m.x1 - v.x1, v.y0 - m.y0, m.y1 - v.y1);
            v128_t vreq = wasm_i32x4_splat(enc_req);
            v128_t bad = wasm_i32x4_lt(vm, vreq);
            if (wasm_v128_any_true(bad)) {
                int32_t e0 = wasm_i32x4_extract_lane(vm, 0);
                int32_t e1 = wasm_i32x4_extract_lane(vm, 1);
                int32_t min_e = e0 < e1 ? e0 : e1;
                push_violation(rep, DRC_VIA_ENCLOSURE, LAYER_VIA1, v.x0, v.y0, v.x1, v.y1, min_e, enc_req);
            }
        }
        if (t2 < 0 || m2.tiles[t2].solid == 0) {
            push_violation(rep, DRC_VIA_ENCLOSURE, LAYER_VIA1, v.x0, v.y0, v.x1, v.y1, 0, enc_req);
        }
    }

    // 4. Windowed metal density audit on M1/M2 using relaxed-SIMD accumulation
    float density_acc = 0.0f;
    v128_t v_sum = wasm_f32x4_splat(0.0f);
    for (int32_t wy = 0; wy < 1200; wy += 300) {
        for (int32_t wx = 0; wx < 1800; wx += 450) {
            int32_t t = plane_find_point(&m1, wx + 150, wy + 150);
            float hit = (t >= 0 && m1.tiles[t].solid) ? 1.0f : 0.0f;
            v128_t vh = wasm_f32x4_splat(hit);
            v128_t vw = wasm_f32x4_make(0.25f, 0.5f, 0.75f, 1.0f);
            v_sum = wasm_f32x4_relaxed_madd(vh, vw, v_sum);
        }
    }
    float lanes[4];
    wasm_v128_store(lanes, v_sum);
    density_acc = lanes[0] + lanes[1] + lanes[2] + lanes[3];
    rep->total_perimeter += (uint64_t)(density_acc * 100.0f);
}
