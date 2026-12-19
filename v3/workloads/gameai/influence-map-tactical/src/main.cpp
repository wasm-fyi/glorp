#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"
#include "xxhash.h"

extern "C" {
void tac_mem_reset(void);
void tac_mem_archive_turn(int32_t turn, const float *ally, const float *enemy,
                          const float *tension, const float *vuln);
int32_t tac_mem_temporal_flux(int32_t turn_a, int32_t turn_b);
}

static constexpr int GRID_W = 64;
static constexpr int GRID_H = 64;
static constexpr int GRID_N = GRID_W * GRID_H;

struct TacticalUnit {
    float x;
    float y;
    float vx;
    float vy;
    float strength;
    float radius;
    int team; // 0 = ally, 1 = enemy
};

struct TacticalMap {
    uint8_t blocked[GRID_N];
    float ally[GRID_N];
    float enemy[GRID_N];
    float control[GRID_N];
    float tension[GRID_N];
    float vulnerability[GRID_N];
    float scratch[GRID_N];
};

static void build_terrain_chokes(TacticalMap *m) {
    for (int i = 0; i < GRID_N; i++) m->blocked[i] = 0;
    // Border ridges
    for (int x = 0; x < GRID_W; x++) {
        m->blocked[x] = 1;
        m->blocked[(GRID_H - 1) * GRID_W + x] = 1;
    }
    for (int y = 0; y < GRID_H; y++) {
        m->blocked[y * GRID_W] = 1;
        m->blocked[y * GRID_W + (GRID_W - 1)] = 1;
    }
    // Central river / canyon barrier with 3 tactical choke bridges
    for (int y = 8; y < 56; y++) {
        bool bridge_north = (y >= 15 && y <= 17);
        bool bridge_mid   = (y >= 30 && y <= 33);
        bool bridge_south = (y >= 46 && y <= 48);
        if (!bridge_north && !bridge_mid && !bridge_south) {
            m->blocked[y * GRID_W + 31] = 1;
            m->blocked[y * GRID_W + 32] = 1;
        }
    }
    // Ruins / bunker pillars creating flanking corridors
    for (int y = 18; y <= 24; y++) {
        for (int x = 18; x <= 21; x++) m->blocked[y * GRID_W + x] = 1;
        for (int x = 42; x <= 45; x++) m->blocked[y * GRID_W + x] = 1;
    }
    for (int y = 39; y <= 45; y++) {
        for (int x = 16; x <= 19; x++) m->blocked[y * GRID_W + x] = 1;
        for (int x = 44; x <= 47; x++) m->blocked[y * GRID_W + x] = 1;
    }
}

static void stamp_units(TacticalMap *m, const TacticalUnit *units, int count) {
    for (int i = 0; i < GRID_N; i++) {
        m->ally[i] = 0.0f;
        m->enemy[i] = 0.0f;
    }
    for (int u = 0; u < count; u++) {
        const TacticalUnit &un = units[u];
        int cx = (int)(un.x + 0.5f);
        int cy = (int)(un.y + 0.5f);
        int r = (int)ceilf(un.radius);
        float inv_r2 = 1.0f / (un.radius * un.radius + 1.0f);
        for (int dy = -r; dy <= r; dy++) {
            int y = cy + dy;
            if (y <= 0 || y >= GRID_H - 1) continue;
            for (int dx = -r; dx <= r; dx++) {
                int x = cx + dx;
                if (x <= 0 || x >= GRID_W - 1) continue;
                int idx = y * GRID_W + x;
                if (m->blocked[idx]) continue;
                float d2 = (float)(dx * dx + dy * dy);
                float val = un.strength * expf(-d2 * inv_r2 * 1.4f);
                if (un.team == 0) {
                    m->ally[idx] += val;
                } else {
                    m->enemy[idx] += val;
                }
            }
        }
    }
}

// Tail-recursive iterative momentum relaxation diffusion across walkable cells
static void diffuse_pass_tail(float * __restrict__ field, float * __restrict__ tmp,
                              const uint8_t * __restrict__ blocked,
                              int step, int max_steps, float decay, float momentum) {
    if (step >= max_steps) return;

    const v128_t v_decay = wasm_f32x4_splat(decay);
    const v128_t v_mom   = wasm_f32x4_splat(momentum);
    const v128_t v_inv_m = wasm_f32x4_splat(1.0f - momentum);
    const v128_t v_diag  = wasm_f32x4_splat(0.70710678f);

    for (int y = 1; y < GRID_H - 1; y++) {
        int row = y * GRID_W;
        for (int x = 1; x < GRID_W - 1; x += 4) {
            if (x + 3 >= GRID_W - 1) {
                for (int k = x; k < GRID_W - 1; k++) {
                    int i = row + k;
                    if (blocked[i]) { tmp[i] = 0.0f; continue; }
                    float best = field[i];
                    float n0 = field[i - 1], n1 = field[i + 1];
                    float n2 = field[i - GRID_W], n3 = field[i + GRID_W];
                    if (n0 > best) best = n0;
                    if (n1 > best) best = n1;
                    if (n2 > best) best = n2;
                    if (n3 > best) best = n3;
                    tmp[i] = field[i] * momentum + best * decay * (1.0f - momentum);
                }
                break;
            }
            int i = row + x;
            v128_t c  = wasm_v128_load(&field[i]);
            v128_t l  = wasm_v128_load(&field[i - 1]);
            v128_t r  = wasm_v128_load(&field[i + 1]);
            v128_t u  = wasm_v128_load(&field[i - GRID_W]);
            v128_t d  = wasm_v128_load(&field[i + GRID_W]);
            v128_t ul = wasm_f32x4_mul(wasm_v128_load(&field[i - GRID_W - 1]), v_diag);
            v128_t ur = wasm_f32x4_mul(wasm_v128_load(&field[i - GRID_W + 1]), v_diag);
            v128_t dl = wasm_f32x4_mul(wasm_v128_load(&field[i + GRID_W - 1]), v_diag);
            v128_t dr = wasm_f32x4_mul(wasm_v128_load(&field[i + GRID_W + 1]), v_diag);

            v128_t mx = wasm_f32x4_relaxed_max(c, l);
            mx = wasm_f32x4_relaxed_max(mx, r);
            mx = wasm_f32x4_relaxed_max(mx, u);
            mx = wasm_f32x4_relaxed_max(mx, d);
            mx = wasm_f32x4_relaxed_max(mx, ul);
            mx = wasm_f32x4_relaxed_max(mx, ur);
            mx = wasm_f32x4_relaxed_max(mx, dl);
            mx = wasm_f32x4_relaxed_max(mx, dr);

            v128_t dec = wasm_f32x4_mul(mx, v_decay);
            v128_t blended = wasm_f32x4_relaxed_madd(c, v_mom, wasm_f32x4_mul(dec, v_inv_m));
            wasm_v128_store(&tmp[i], blended);
            for (int k = 0; k < 4; k++) {
                if (blocked[i + k]) tmp[i + k] = 0.0f;
            }
        }
    }

    for (int i = 0; i < GRID_N; i += 4) {
        wasm_v128_store(&field[i], wasm_v128_load(&tmp[i]));
    }

    [[clang::musttail]]
    return diffuse_pass_tail(field, tmp, blocked, step + 1, max_steps, decay, momentum);
}

static void compute_composite_layers(TacticalMap *m) {
    for (int i = 0; i < GRID_N; i += 4) {
        v128_t a = wasm_v128_load(&m->ally[i]);
        v128_t e = wasm_v128_load(&m->enemy[i]);
        v128_t ctrl = wasm_f32x4_sub(a, e);
        v128_t tens = wasm_f32x4_add(a, e);
        v128_t abs_ctrl = wasm_f32x4_abs(ctrl);
        v128_t vuln = wasm_f32x4_sub(tens, abs_ctrl);
        wasm_v128_store(&m->control[i], ctrl);
        wasm_v128_store(&m->tension[i], tens);
        wasm_v128_store(&m->vulnerability[i], vuln);
    }
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    tac_mem_reset();

    TacticalMap *map = (TacticalMap *)glorp_malloc(sizeof(TacticalMap));
    build_terrain_chokes(map);

    TacticalUnit units[12] = {
        {12.0f, 16.0f,  0.9f,  0.1f, 8.5f, 7.0f, 0},
        {14.0f, 31.0f,  0.8f,  0.0f, 10.0f, 8.0f, 0},
        {11.0f, 47.0f,  0.7f, -0.2f, 7.5f, 6.5f, 0},
        {20.0f, 29.0f,  0.6f,  0.3f, 6.5f, 6.0f, 0},
        { 8.0f, 24.0f,  0.5f,  0.1f, 9.0f, 9.0f, 0},
        {23.0f, 42.0f,  0.4f, -0.1f, 5.5f, 5.5f, 0},
        {50.0f, 16.0f, -0.8f,  0.2f, 9.0f, 7.5f, 1},
        {48.0f, 32.0f, -0.9f, -0.1f, 11.0f, 8.5f, 1},
        {51.0f, 47.0f, -0.7f,  0.0f, 8.0f, 7.0f, 1},
        {38.0f, 17.0f, -0.5f,  0.3f, 6.0f, 6.0f, 1},
        {39.0f, 32.0f, -0.6f, -0.2f, 7.5f, 6.5f, 1},
        {55.0f, 30.0f, -0.4f,  0.1f, 9.5f, 9.0f, 1},
    };

    uint64_t digest = glorp_fnv1a64_init();

    for (int turn = 0; turn < 6; turn++) {
        stamp_units(map, units, 12);
        diffuse_pass_tail(map->ally, map->scratch, map->blocked, 0, 8, 0.86f, 0.35f);
        diffuse_pass_tail(map->enemy, map->scratch, map->blocked, 0, 8, 0.86f, 0.35f);
        compute_composite_layers(map);
        tac_mem_archive_turn(turn, map->ally, map->enemy, map->tension, map->vulnerability);

        // Locate safest flanking cell (min enemy threat with positive control & non-trivial tension)
        // and highest-tension choke point
        int best_flank_idx = -1;
        float best_flank_score = -1e9f;
        int best_choke_idx = -1;
        float best_choke_score = -1e9f;

        for (int y = 2; y < GRID_H - 2; y++) {
            for (int x = 2; x < GRID_W - 2; x++) {
                int idx = y * GRID_W + x;
                if (map->blocked[idx]) continue;
                int wall_nbrs = map->blocked[idx - 1] + map->blocked[idx + 1] +
                                map->blocked[idx - GRID_W] + map->blocked[idx + GRID_W];
                float choke_score = map->tension[idx] * (1.0f + 0.85f * (float)wall_nbrs);
                if (choke_score > best_choke_score) {
                    best_choke_score = choke_score;
                    best_choke_idx = idx;
                }
                float flank_score = map->control[idx] - 1.4f * map->enemy[idx] - 0.3f * map->vulnerability[idx];
                if (x > 26 && flank_score > best_flank_score) {
                    best_flank_score = flank_score;
                    best_flank_idx = idx;
                }
            }
        }

        digest = glorp_fnv1a64_u64(digest, (uint64_t)(uint32_t)best_flank_idx);
        digest = glorp_fnv1a64_u64(digest, (uint64_t)(uint32_t)best_choke_idx);
        digest = glorp_fnv1a64_u64(digest, (uint64_t)(int64_t)(best_choke_score * 1000.0f));
        digest = glorp_fnv1a64_u64(digest, (uint64_t)(int64_t)(best_flank_score * 1000.0f));

        if (turn > 0) {
            int32_t flux = tac_mem_temporal_flux(turn, turn - 1);
            digest = glorp_fnv1a64_u64(digest, (uint64_t)(uint32_t)flux);
        }

        // Advance units safely along gradient
        for (int u = 0; u < 12; u++) {
            float nx = units[u].x + units[u].vx;
            float ny = units[u].y + units[u].vy;
            int ix = (int)(nx + 0.5f);
            int iy = (int)(ny + 0.5f);
            if (ix > 1 && ix < GRID_W - 2 && iy > 1 && iy < GRID_H - 2 &&
                !map->blocked[iy * GRID_W + ix]) {
                units[u].x = nx;
                units[u].y = ny;
            } else {
                units[u].vy = -units[u].vy + 0.25f;
            }
        }
    }

    uint64_t grid_hash = XXH64(map->tension, sizeof(map->tension), 0x54414354ULL);
    uint64_t vuln_hash = XXH64(map->vulnerability, sizeof(map->vulnerability), 0x56554c4eULL);
    digest = glorp_fnv1a64_u64(digest, grid_hash);
    digest = glorp_fnv1a64_u64(digest, vuln_hash);
    return digest;
}
