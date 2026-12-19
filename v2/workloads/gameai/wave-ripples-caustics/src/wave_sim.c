#include "wave_sim.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static void *alloc_aligned16(size_t bytes) {
    uint8_t *raw = (uint8_t *)glorp_calloc(1, bytes + 15u);
    uintptr_t addr = ((uintptr_t)raw + 15u) & ~(uintptr_t)15u;
    return (void *)addr;
}

void wave_grid_init(WaveGrid *g) {
    g->h_prev = (float *)alloc_aligned16(WAVE_CELLS * sizeof(float));
    g->h_curr = (float *)alloc_aligned16(WAVE_CELLS * sizeof(float));
    g->h_next = (float *)alloc_aligned16(WAVE_CELLS * sizeof(float));
    g->damping = (float *)alloc_aligned16(WAVE_CELLS * sizeof(float));
    g->caustic = (float *)alloc_aligned16(WAVE_CELLS * sizeof(float));
    g->nx = (float *)alloc_aligned16(WAVE_CELLS * sizeof(float));
    g->ny = (float *)alloc_aligned16(WAVE_CELLS * sizeof(float));
    g->nz = (float *)alloc_aligned16(WAVE_CELLS * sizeof(float));
    g->solid = (uint8_t *)alloc_aligned16(WAVE_CELLS * sizeof(uint8_t));

    for (int y = 0; y < WAVE_H; y++) {
        for (int x = 0; x < WAVE_W; x++) {
            int idx = y * WAVE_W + x;
            /* Absorbing sponge layer within 8 cells of outer boundary */
            int bx = (x < WAVE_W - 1 - x) ? x : (WAVE_W - 1 - x);
            int by = (y < WAVE_H - 1 - y) ? y : (WAVE_H - 1 - y);
            int b = (bx < by) ? bx : by;
            float damp = 0.994f;
            if (b < 8) {
                float t = (float)(8 - b) / 8.0f;
                damp -= 0.085f * t * t;
            }
            g->damping[idx] = damp;

            /* Reflective circular pillar + angled harbor jetty */
            int dx = x - 44;
            int dy = y - 54;
            int is_pillar = (dx * dx + dy * dy <= 49);
            int is_jetty = (y >= 78 && y <= 82 && x >= 56 && x <= 102);
            if (x == 0 || x == WAVE_W - 1 || y == 0 || y == WAVE_H - 1 || is_pillar || is_jetty) {
                g->solid[idx] = 1;
            }
        }
    }
}

void wave_add_ripple(WaveGrid *g, int cx, int cy, float radius, float amp) {
    int r = (int)radius + 1;
    float inv_r2 = 1.0f / (radius * radius);
    int y0 = (cy - r < 1) ? 1 : cy - r;
    int y1 = (cy + r > WAVE_H - 2) ? WAVE_H - 2 : cy + r;
    int x0 = (cx - r < 1) ? 1 : cx - r;
    int x1 = (cx + r > WAVE_W - 2) ? WAVE_W - 2 : cx + r;

    for (int y = y0; y <= y1; y++) {
        for (int x = x0; x <= x1; x++) {
            int idx = y * WAVE_W + x;
            if (g->solid[idx]) continue;
            float dx = (float)(x - cx);
            float dy = (float)(y - cy);
            float d2 = (dx * dx + dy * dy) * inv_r2;
            if (d2 < 1.0f) {
                float w = 0.5f * (1.0f + cosf(3.14159265f * sqrtf(d2)));
                g->h_curr[idx] += amp * w;
                g->h_prev[idx] += amp * 0.35f * w;
            }
        }
    }
}

void wave_step(WaveGrid *g, float c2_dt2) {
    const v128_t v_two = wasm_f32x4_splat(2.0f);
    const v128_t v_c2 = wasm_f32x4_splat(c2_dt2);
    const v128_t v_w_orth = wasm_f32x4_splat(0.8f);
    const v128_t v_w_diag = wasm_f32x4_splat(0.2f);
    const v128_t v_four = wasm_f32x4_splat(4.0f);
    const v128_t v_zero = wasm_f32x4_splat(0.0f);

    /* Enforce reflective Neumann boundary on internal solid obstacles via neighbor average */
    for (int y = 1; y < WAVE_H - 1; y++) {
        for (int x = 1; x < WAVE_W - 1; x++) {
            int idx = y * WAVE_W + x;
            if (!g->solid[idx]) continue;
            float sum = 0.0f;
            int cnt = 0;
            if (!g->solid[idx - 1]) { sum += g->h_curr[idx - 1]; cnt++; }
            if (!g->solid[idx + 1]) { sum += g->h_curr[idx + 1]; cnt++; }
            if (!g->solid[idx - WAVE_W]) { sum += g->h_curr[idx - WAVE_W]; cnt++; }
            if (!g->solid[idx + WAVE_W]) { sum += g->h_curr[idx + WAVE_W]; cnt++; }
            g->h_curr[idx] = (cnt > 0) ? (sum / (float)cnt) : 0.0f;
        }
    }

    for (int y = 1; y < WAVE_H - 1; y++) {
        int row = y * WAVE_W;
        /* Process interior in SIMD128 chunks of 4 floats */
        for (int x = 4; x < WAVE_W - 4; x += 4) {
            int idx = row + x;
            v128_t hc = wasm_v128_load(&g->h_curr[idx]);
            v128_t hp = wasm_v128_load(&g->h_prev[idx]);
            v128_t damp = wasm_v128_load(&g->damping[idx]);

            v128_t hl = wasm_v128_load(&g->h_curr[idx - 1]);
            v128_t hr = wasm_v128_load(&g->h_curr[idx + 1]);
            v128_t hu = wasm_v128_load(&g->h_curr[idx - WAVE_W]);
            v128_t hd = wasm_v128_load(&g->h_curr[idx + WAVE_W]);

            v128_t hul = wasm_v128_load(&g->h_curr[idx - WAVE_W - 1]);
            v128_t hur = wasm_v128_load(&g->h_curr[idx - WAVE_W + 1]);
            v128_t hdl = wasm_v128_load(&g->h_curr[idx + WAVE_W - 1]);
            v128_t hdr = wasm_v128_load(&g->h_curr[idx + WAVE_W + 1]);

            v128_t orth = wasm_f32x4_sub(wasm_f32x4_add(wasm_f32x4_add(hl, hr), wasm_f32x4_add(hu, hd)),
                                         wasm_f32x4_mul(v_four, hc));
            v128_t diag = wasm_f32x4_sub(wasm_f32x4_add(wasm_f32x4_add(hul, hur), wasm_f32x4_add(hdl, hdr)),
                                         wasm_f32x4_mul(v_four, hc));
            v128_t lap = wasm_f32x4_add(wasm_f32x4_mul(v_w_orth, orth), wasm_f32x4_mul(v_w_diag, diag));

            v128_t vel = wasm_f32x4_sub(hc, hp);
            v128_t next = wasm_f32x4_add(
                wasm_f32x4_sub(wasm_f32x4_mul(v_two, hc), hp),
                wasm_f32x4_mul(v_c2, lap));
            next = wasm_f32x4_sub(next, wasm_f32x4_mul(wasm_f32x4_sub(v_two, damp),
                wasm_f32x4_mul(wasm_f32x4_splat(0.05f), vel)));
            next = wasm_f32x4_mul(next, damp);

            /* Zero out solid cells */
            uint32_t m0 = g->solid[idx] ? 0u : 0xFFFFFFFFu;
            uint32_t m1 = g->solid[idx + 1] ? 0u : 0xFFFFFFFFu;
            uint32_t m2 = g->solid[idx + 2] ? 0u : 0xFFFFFFFFu;
            uint32_t m3 = g->solid[idx + 3] ? 0u : 0xFFFFFFFFu;
            v128_t mask = wasm_u32x4_make(m0, m1, m2, m3);
            next = wasm_v128_bitselect(next, v_zero, mask);
            wasm_v128_store(&g->h_next[idx], next);
        }
        /* Handle border columns x=1..3 and WAVE_W-4..WAVE_W-2 */
        for (int x = 1; x < 4; x++) {
            int idx = row + x;
            if (g->solid[idx]) { g->h_next[idx] = 0.0f; continue; }
            float hc = g->h_curr[idx];
            float lap = (g->h_curr[idx - 1] + g->h_curr[idx + 1] + g->h_curr[idx - WAVE_W] + g->h_curr[idx + WAVE_W] - 4.0f * hc);
            g->h_next[idx] = ((2.0f * hc - g->h_prev[idx]) + c2_dt2 * lap) * g->damping[idx];
        }
        for (int x = WAVE_W - 4; x < WAVE_W - 1; x++) {
            int idx = row + x;
            if (g->solid[idx]) { g->h_next[idx] = 0.0f; continue; }
            float hc = g->h_curr[idx];
            float lap = (g->h_curr[idx - 1] + g->h_curr[idx + 1] + g->h_curr[idx - WAVE_W] + g->h_curr[idx + WAVE_W] - 4.0f * hc);
            g->h_next[idx] = ((2.0f * hc - g->h_prev[idx]) + c2_dt2 * lap) * g->damping[idx];
        }
    }

    float *tmp = g->h_prev;
    g->h_prev = g->h_curr;
    g->h_curr = g->h_next;
    g->h_next = tmp;
}

void wave_compute_normals_and_caustics(WaveGrid *g, float depth) {
    memset(g->caustic, 0, WAVE_CELLS * sizeof(float));
    const v128_t v_one = wasm_f32x4_splat(1.0f);
    const v128_t v_scale = wasm_f32x4_splat(1.8f);
    const float ior_ratio = 0.75f; /* n_air / n_water */

    for (int y = 1; y < WAVE_H - 1; y++) {
        int row = y * WAVE_W;
        for (int x = 4; x < WAVE_W - 4; x += 4) {
            int idx = row + x;
            v128_t hl = wasm_v128_load(&g->h_curr[idx - 1]);
            v128_t hr = wasm_v128_load(&g->h_curr[idx + 1]);
            v128_t hu = wasm_v128_load(&g->h_curr[idx - WAVE_W]);
            v128_t hd = wasm_v128_load(&g->h_curr[idx + WAVE_W]);

            v128_t gx = wasm_f32x4_mul(wasm_f32x4_sub(hl, hr), v_scale);
            v128_t gy = wasm_f32x4_mul(wasm_f32x4_sub(hu, hd), v_scale);
            v128_t len2 = wasm_f32x4_add(wasm_f32x4_add(wasm_f32x4_mul(gx, gx), wasm_f32x4_mul(gy, gy)), v_one);
            v128_t inv_len = wasm_f32x4_div(v_one, wasm_f32x4_sqrt(len2));

            v128_t nx = wasm_f32x4_mul(gx, inv_len);
            v128_t ny = wasm_f32x4_mul(gy, inv_len);
            v128_t nz = inv_len;

            wasm_v128_store(&g->nx[idx], nx);
            wasm_v128_store(&g->ny[idx], ny);
            wasm_v128_store(&g->nz[idx], nz);
        }

        /* Snell refraction onto pool floor for caustic energy accumulation */
        for (int x = 4; x < WAVE_W - 4; x++) {
            int idx = row + x;
            if (g->solid[idx]) continue;
            float rnx = g->nx[idx];
            float rny = g->ny[idx];
            float rnz = g->nz[idx];
            /* Incident sun vector I = (0, 0, -1), cos_i = rnz */
            float k = 1.0f - ior_ratio * ior_ratio * (1.0f - rnz * rnz);
            float cos_t = (k > 0.0f) ? sqrtf(k) : 0.0f;
            float factor = ior_ratio * rnz - cos_t;
            float rx = ior_ratio * 0.0f + factor * rnx;
            float ry = ior_ratio * 0.0f + factor * rny;
            float rz = -ior_ratio + factor * rnz;
            if (rz >= -0.05f) rz = -0.05f;
            float t_hit = -depth / rz;
            float px = (float)x + rx * t_hit;
            float py = (float)y + ry * t_hit;

            int ix = (int)floorf(px);
            int iy = (int)floorf(py);
            if (ix >= 1 && ix < WAVE_W - 2 && iy >= 1 && iy < WAVE_H - 2) {
                float fx = px - (float)ix;
                float fy = py - (float)iy;
                int base = iy * WAVE_W + ix;
                g->caustic[base] += (1.0f - fx) * (1.0f - fy);
                g->caustic[base + 1] += fx * (1.0f - fy);
                g->caustic[base + WAVE_W] += (1.0f - fx) * fy;
                g->caustic[base + WAVE_W + 1] += fx * fy;
            }
        }
    }
}
