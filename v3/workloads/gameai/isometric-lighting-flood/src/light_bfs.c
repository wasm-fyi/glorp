#include "chunk.h"
#include "xxhash.h"
#include <wasm_simd128.h>

static const int DX[6] = {1, -1, 0, 0, 0, 0};
static const int DY[6] = {0, 0, 1, -1, 0, 0};
static const int DZ[6] = {0, 0, 0, 0, 1, -1};

static inline void emit_rgb_for_block(uint8_t blk, uint8_t rgb[3]) {
    if (blk == BLK_TORCH_WARM) {
        rgb[0] = 15; rgb[1] = 10; rgb[2] = 4;
    } else if (blk == BLK_CRYSTAL_ARC) {
        rgb[0] = 4; rgb[1] = 13; rgb[2] = 15;
    } else if (blk == BLK_BRAZIER_GRN) {
        rgb[0] = 5; rgb[1] = 15; rgb[2] = 7;
    } else {
        rgb[0] = 0; rgb[1] = 0; rgb[2] = 0;
    }
}

static inline int block_attenuation(uint8_t blk, int ch) {
    switch (blk) {
        case BLK_AIR:
        case BLK_TORCH_WARM:
        case BLK_CRYSTAL_ARC:
        case BLK_BRAZIER_GRN:
            return 1;
        case BLK_LEAVES:
            return 2;
        case BLK_WATER:
            return (ch == 2) ? 1 : 2; /* water absorbs red/green more than blue */
        case BLK_GLASS_RED:
            return (ch == 0) ? 1 : 4;
        case BLK_GLASS_BLUE:
            return (ch == 2) ? 1 : 4;
        default:
            return 16; /* opaque stone */
    }
}

static void propagate_tail(VoxelChunk *c, int ch) {
    if (c->add_head >= c->add_tail) return;

    int batch = 0;
    while (c->add_head < c->add_tail && batch < 256) {
        LightNode node = c->add_q[c->add_head++];
        batch++;
        int idx = node.idx;
        uint8_t cur = get_nibble(c->light[idx], ch);
        if (cur <= 1) continue;

        int x = idx & 31;
        int z = (idx >> 5) & 31;
        int y = (idx >> 10) & 31;

        for (int dir = 0; dir < 6; dir++) {
            int nx = x + DX[dir];
            int ny = y + DY[dir];
            int nz = z + DZ[dir];
            if ((unsigned)nx >= CX || (unsigned)ny >= CY || (unsigned)nz >= CZ) continue;
            int nidx = voxel_idx(nx, ny, nz);
            int atten = block_attenuation(c->blocks[nidx], ch);
            if (atten >= 16) continue;

            /* Skylight propagates straight downward through air without decay */
            int step = (ch == 3 && dir == 3 && cur == 15 && c->blocks[nidx] == BLK_AIR) ? 0 : atten;
            int next_val = (int)cur - step;
            if (next_val <= 0) continue;

            uint8_t old = get_nibble(c->light[nidx], ch);
            if ((uint8_t)next_val > old) {
                c->light[nidx] = set_nibble(c->light[nidx], ch, (uint8_t)next_val);
                if (c->add_tail < CVOL * 2) {
                    c->add_q[c->add_tail++] = (LightNode){nidx, (uint8_t)next_val};
                }
            }
        }
    }

    __attribute__((musttail))
    return propagate_tail(c, ch);
}

static void removal_tail(VoxelChunk *c, int ch) {
    if (c->rem_head >= c->rem_tail) return;

    int batch = 0;
    while (c->rem_head < c->rem_tail && batch < 256) {
        LightNode node = c->rem_q[c->rem_head++];
        batch++;
        int idx = node.idx;
        uint8_t old_val = node.val;

        int x = idx & 31;
        int z = (idx >> 5) & 31;
        int y = (idx >> 10) & 31;

        for (int dir = 0; dir < 6; dir++) {
            int nx = x + DX[dir];
            int ny = y + DY[dir];
            int nz = z + DZ[dir];
            if ((unsigned)nx >= CX || (unsigned)ny >= CY || (unsigned)nz >= CZ) continue;
            int nidx = voxel_idx(nx, ny, nz);
            uint8_t nval = get_nibble(c->light[nidx], ch);
            if (nval == 0) continue;

            if (nval < old_val || (ch == 3 && dir == 3 && old_val == 15 && nval == 15)) {
                c->light[nidx] = set_nibble(c->light[nidx], ch, 0);
                if (c->rem_tail < CVOL * 2) {
                    c->rem_q[c->rem_tail++] = (LightNode){nidx, nval};
                }
            } else if (nval >= old_val) {
                /* Neighbor is fed by another brighter source: re-flood from it */
                if (c->add_tail < CVOL * 2) {
                    c->add_q[c->add_tail++] = (LightNode){nidx, nval};
                }
            }
        }
    }

    __attribute__((musttail))
    return removal_tail(c, ch);
}

void light_solve_channel(VoxelChunk *c, int ch) {
    propagate_tail(c, ch);
    c->add_head = c->add_tail = 0;
}

void light_seed_skylight(VoxelChunk *c) {
    c->add_head = c->add_tail = 0;
    for (int z = 0; z < CZ; z++) {
        for (int x = 0; x < CX; x++) {
            uint8_t sky = 15;
            for (int y = CY - 1; y >= 0; y--) {
                int idx = voxel_idx(x, y, z);
                uint8_t blk = c->blocks[idx];
                int att = block_attenuation(blk, 3);
                if (att >= 16) break;
                if (att > 1) {
                    if (sky <= (uint8_t)(att - 1)) break;
                    sky -= (uint8_t)(att - 1);
                }
                c->light[idx] = set_nibble(c->light[idx], 3, sky);
                c->add_q[c->add_tail++] = (LightNode){idx, sky};
            }
        }
    }
    light_solve_channel(c, 3);
}

void light_seed_emitters(VoxelChunk *c) {
    for (int ch = 0; ch < 3; ch++) {
        c->add_head = c->add_tail = 0;
        for (int i = 0; i < CVOL; i++) {
            uint8_t rgb[3];
            emit_rgb_for_block(c->blocks[i], rgb);
            if (rgb[ch] > 0) {
                c->light[i] = set_nibble(c->light[i], ch, rgb[ch]);
                c->add_q[c->add_tail++] = (LightNode){i, rgb[ch]};
            }
        }
        light_solve_channel(c, ch);
    }
}

void light_remove_block_and_relight(VoxelChunk *c, int x, int y, int z, uint8_t new_blk) {
    int idx = voxel_idx(x, y, z);
    c->blocks[idx] = new_blk;

    for (int ch = 0; ch < 4; ch++) {
        c->rem_head = c->rem_tail = 0;
        c->add_head = c->add_tail = 0;
        uint8_t old_val = get_nibble(c->light[idx], ch);
        if (old_val > 0) {
            c->light[idx] = set_nibble(c->light[idx], ch, 0);
            c->rem_q[c->rem_tail++] = (LightNode){idx, old_val};
            removal_tail(c, ch);
        }
        /* Also check neighbors in case opening an air block exposes external light */
        if (new_blk == BLK_AIR) {
            for (int dir = 0; dir < 6; dir++) {
                int nx = x + DX[dir], ny = y + DY[dir], nz = z + DZ[dir];
                if ((unsigned)nx >= CX || (unsigned)ny >= CY || (unsigned)nz >= CZ) continue;
                int nidx = voxel_idx(nx, ny, nz);
                uint8_t nv = get_nibble(c->light[nidx], ch);
                if (nv > 1 && c->add_tail < CVOL * 2) {
                    c->add_q[c->add_tail++] = (LightNode){nidx, nv};
                }
            }
        }
        propagate_tail(c, ch);
    }
}

void light_place_emitter(VoxelChunk *c, int x, int y, int z, uint8_t emitter_blk) {
    int idx = voxel_idx(x, y, z);
    c->blocks[idx] = emitter_blk;
    uint8_t rgb[3];
    emit_rgb_for_block(emitter_blk, rgb);
    for (int ch = 0; ch < 3; ch++) {
        c->add_head = c->add_tail = 0;
        if (rgb[ch] > get_nibble(c->light[idx], ch)) {
            c->light[idx] = set_nibble(c->light[idx], ch, rgb[ch]);
            c->add_q[c->add_tail++] = (LightNode){idx, rgb[ch]};
            light_solve_channel(c, ch);
        }
    }
}

uint64_t composite_isometric_and_hash(const VoxelChunk *c, float sky_tint_r, float sky_tint_g, float sky_tint_b) {
    float accum[4] = {0.0f, 0.0f, 0.0f, 0.0f};
    const v128_t v_sky = wasm_f32x4_make(sky_tint_r, sky_tint_g, sky_tint_b, 1.0f);
    const v128_t v_inv15 = wasm_f32x4_splat(1.0f / 15.0f);
    const v128_t v_zero = wasm_f32x4_splat(0.0f);
    const v128_t v_one  = wasm_f32x4_splat(1.0f);
    v128_t v_sum = v_zero;

    for (int i = 0; i < CVOL; i++) {
        uint16_t p = c->light[i];
        if (p == 0) continue;
        float r = (float)(p & 0xF);
        float g = (float)((p >> 4) & 0xF);
        float b = (float)((p >> 8) & 0xF);
        float s = (float)((p >> 12) & 0xF);

        v128_t torch = wasm_f32x4_mul(wasm_f32x4_make(r, g, b, 0.0f), v_inv15);
        v128_t sky   = wasm_f32x4_splat(s * (1.0f / 15.0f));
        v128_t lit   = wasm_f32x4_relaxed_madd(sky, v_sky, torch);
        v128_t over  = wasm_f32x4_gt(lit, v_one);
        v128_t clamped = wasm_i32x4_relaxed_laneselect(v_one, lit, over);
        v_sum = wasm_f32x4_add(v_sum, clamped);
    }

    wasm_v128_store(accum, v_sum);
    uint64_t h = XXH64(c->light, sizeof(c->light), 0x4C494748ULL);
    for (int k = 0; k < 3; k++) {
        uint64_t q = (uint64_t)(int64_t)(accum[k] * 1024.0f);
        h ^= q * 1099511628211ULL;
        h = (h << 13) | (h >> 51);
    }
    return h;
}
