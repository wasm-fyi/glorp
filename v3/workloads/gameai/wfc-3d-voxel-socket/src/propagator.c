#include "wfc.h"
#include "math.h"
#include <wasm_simd128.h>

WfcGrid *g_active_grid = NULL;

static inline int32_t cell_index(int32_t x, int32_t y, int32_t z) {
    return (y * WFC_GRID_Z + z) * WFC_GRID_X + x;
}

static inline uint64_t union_compat(const WfcRuleset *rules, uint64_t dom, int face) {
    uint64_t acc = 0;
    uint64_t m = dom;
    while (m != 0) {
        int bit = __builtin_ctzll(m);
        m &= (m - 1ULL);
        acc |= rules->compat[bit][face];
    }
    return acc;
}

/*
 * Computes weighted Shannon entropy of a voxel's superposition bitmask using
 * Wasm 3.0 relaxed SIMD (`wasm_f32x4_relaxed_madd`, `wasm_i32x4_relaxed_laneselect`).
 */
float wfc_cell_entropy_simd(const WfcRuleset *rules, uint64_t mask) {
    v128_t acc_w = wasm_f32x4_splat(0.0f);
    v128_t acc_wlw = wasm_f32x4_splat(0.0f);
    v128_t ones = wasm_f32x4_splat(1.0f);

    int32_t n = rules->num_states;
    for (int32_t base = 0; base < n; base += 4) {
        uint32_t nibble = (uint32_t)((mask >> base) & 0xFu);
        if (nibble == 0) continue;

        v128_t active = wasm_i32x4_make(
            (nibble & 1u) ? -1 : 0,
            (nibble & 2u) ? -1 : 0,
            (nibble & 4u) ? -1 : 0,
            (nibble & 8u) ? -1 : 0
        );
        v128_t vw = wasm_v128_load(&rules->weights[base]);
        v128_t vwlw = wasm_v128_load(&rules->w_log_w[base]);
        v128_t zero = wasm_f32x4_splat(0.0f);

        v128_t sel_w = wasm_i32x4_relaxed_laneselect(vw, zero, active);
        v128_t sel_wlw = wasm_i32x4_relaxed_laneselect(vwlw, zero, active);

        acc_w = wasm_f32x4_relaxed_madd(sel_w, ones, acc_w);
        acc_wlw = wasm_f32x4_relaxed_madd(sel_wlw, ones, acc_wlw);
    }

    float sum_w = wasm_f32x4_extract_lane(acc_w, 0) + wasm_f32x4_extract_lane(acc_w, 1)
                + wasm_f32x4_extract_lane(acc_w, 2) + wasm_f32x4_extract_lane(acc_w, 3);
    float sum_wlw = wasm_f32x4_extract_lane(acc_wlw, 0) + wasm_f32x4_extract_lane(acc_wlw, 1)
                  + wasm_f32x4_extract_lane(acc_wlw, 2) + wasm_f32x4_extract_lane(acc_wlw, 3);

    if (sum_w <= 1e-6f) return 0.0f;
    return logf(sum_w) - (sum_wlw / sum_w);
}

/*
 * Arc-consistency propagation called inside Wasm 3.0 `try_table` via `wfc_try_propagate`.
 * Throws `$tag_wfc_contradiction` on any domain wipeout.
 */
int32_t wfc_propagate_inner(int32_t seed_cell) {
    WfcGrid *g = g_active_grid;
    const WfcRuleset *rules = g->rules;

    int32_t q_head = 0;
    int32_t q_tail = 0;

    if (seed_cell >= 0) {
        g->queue[q_tail++] = (uint16_t)seed_cell;
        g->in_queue[seed_cell] = 1;
    } else {
        for (int32_t i = 0; i < WFC_CELLS; i++) {
            if (g->domains[i] != rules->all_mask) {
                g->queue[q_tail++] = (uint16_t)i;
                g->in_queue[i] = 1;
            }
        }
    }

    static const int dx[6] = { 1, -1, 0, 0, 0, 0 };
    static const int dy[6] = { 0, 0, 0, 0, 1, -1 };
    static const int dz[6] = { 0, 0, 1, -1, 0, 0 };

    while (q_head < q_tail) {
        int32_t c = (int32_t)g->queue[q_head++];
        g->in_queue[c] = 0;
        g->propagations++;

        uint64_t dom = g->domains[c];
        if (dom == 0) {
            while (q_head < q_tail) g->in_queue[g->queue[q_head++]] = 0;
            wfc_throw_contradiction(c, 6);
        }

        int32_t y = c / (WFC_GRID_X * WFC_GRID_Z);
        int32_t rem = c - y * (WFC_GRID_X * WFC_GRID_Z);
        int32_t z = rem / WFC_GRID_X;
        int32_t x = rem - z * WFC_GRID_X;

        for (int f = 0; f < 6; f++) {
            int32_t nx = x + dx[f];
            int32_t ny = y + dy[f];
            int32_t nz = z + dz[f];
            if (nx < 0 || nx >= WFC_GRID_X || ny < 0 || ny >= WFC_GRID_Y || nz < 0 || nz >= WFC_GRID_Z) {
                continue;
            }
            int32_t n_idx = cell_index(nx, ny, nz);
            uint64_t allowed = union_compat(rules, dom, f);
            uint64_t old_m = g->domains[n_idx];
            uint64_t new_m = old_m & allowed;
            if (new_m != old_m) {
                if (g->trail_len < WFC_TRAIL_CAP) {
                    g->trail[g->trail_len].cell = (uint16_t)n_idx;
                    g->trail[g->trail_len].prev_mask = old_m;
                    g->trail_len++;
                }
                g->domains[n_idx] = new_m;
                if (new_m == 0) {
                    while (q_head < q_tail) g->in_queue[g->queue[q_head++]] = 0;
                    wfc_throw_contradiction(n_idx, f);
                }
                if (!g->in_queue[n_idx]) {
                    g->queue[q_tail++] = (uint16_t)n_idx;
                    g->in_queue[n_idx] = 1;
                }
            }
        }
    }

    return 0;
}
