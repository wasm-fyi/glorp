#include "nanovdb.h"
#include "glorp_shim.h"
#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"
#include <string.h>

void nanogrid_init(NanoGrid* g) {
    memset(g, 0, sizeof(*g));
    g->leaf_cap = 2048;
    g->lower_cap = 32;
    g->upper_cap = 8;
    g->leaves = (NanoLeaf*)glorp_malloc(g->leaf_cap * sizeof(NanoLeaf));
    g->lowers = (NanoLower*)glorp_malloc(g->lower_cap * sizeof(NanoLower));
    g->uppers = (NanoUpper*)glorp_malloc(g->upper_cap * sizeof(NanoUpper));
    g->bbox_min[0] = g->bbox_min[1] = g->bbox_min[2] = 0x7FFFFFFF;
    g->bbox_max[0] = g->bbox_max[1] = g->bbox_max[2] = -0x7FFFFFFF;
}

static inline uint32_t upper_hash(uint32_t k) {
    return ((k * 2654435761u) >> 23) & 511u;
}

static int32_t get_or_create_upper(NanoGrid* g, int32_t ix, int32_t iy, int32_t iz) {
    int32_t rx = ix & ~4095;
    int32_t ry = iy & ~4095;
    int32_t rz = iz & ~4095;
    for (uint32_t i = 0; i < g->root_count; ++i) {
        if (g->root_entries[i].rx == rx && g->root_entries[i].ry == ry && g->root_entries[i].rz == rz) {
            return g->root_entries[i].upper_idx;
        }
    }
    if (g->upper_count >= g->upper_cap || g->root_count >= 32) return -1;
    uint32_t uid = g->upper_count++;
    NanoUpper* u = &g->uppers[uid];
    memset(u->child_mask, 0, sizeof(u->child_mask));
    for (int i = 0; i < 512; ++i) { u->ht_keys[i] = -1; u->ht_vals[i] = -1; }
    u->origin[0] = rx; u->origin[1] = ry; u->origin[2] = rz;
    g->root_entries[g->root_count++] = (RootEntry){rx, ry, rz, (int32_t)uid};
    return (int32_t)uid;
}

static int32_t get_or_create_lower(NanoGrid* g, int32_t ix, int32_t iy, int32_t iz) {
    int32_t uid = get_or_create_upper(g, ix, iy, iz);
    if (uid < 0) return -1;
    NanoUpper* u = &g->uppers[uid];

    uint32_t ux = (uint32_t)((ix >> 7) & 31);
    uint32_t uy = (uint32_t)((iy >> 7) & 31);
    uint32_t uz = (uint32_t)((iz >> 7) & 31);
    uint32_t off = (ux << 10) | (uy << 5) | uz;

    uint32_t h = upper_hash(off);
    while (u->ht_keys[h] != -1) {
        if (u->ht_keys[h] == (int32_t)off) return u->ht_vals[h];
        h = (h + 1u) & 511u;
    }
    if (g->lower_count >= g->lower_cap) return -1;
    uint32_t lid = g->lower_count++;
    NanoLower* l = &g->lowers[lid];
    memset(l->child_mask, 0, sizeof(l->child_mask));
    for (int i = 0; i < LOWER_SLOTS; ++i) l->child_idx[i] = -1;
    l->origin[0] = ix & ~127;
    l->origin[1] = iy & ~127;
    l->origin[2] = iz & ~127;

    u->child_mask[off >> 6] |= (1ULL << (off & 63));
    u->ht_keys[h] = (int32_t)off;
    u->ht_vals[h] = (int32_t)lid;
    return (int32_t)lid;
}

static void nanogrid_set_voxel(NanoGrid* g, int32_t ix, int32_t iy, int32_t iz, float dens, float temp) {
    int32_t lid = get_or_create_lower(g, ix, iy, iz);
    if (lid < 0) return;
    NanoLower* l = &g->lowers[lid];

    uint32_t lx = (uint32_t)((ix >> 3) & 15);
    uint32_t ly = (uint32_t)((iy >> 3) & 15);
    uint32_t lz = (uint32_t)((iz >> 3) & 15);
    uint32_t l_off = (lx << 8) | (ly << 4) | lz;

    int32_t leaf_id = l->child_idx[l_off];
    if (leaf_id < 0) {
        if (g->leaf_count >= g->leaf_cap) return;
        leaf_id = (int32_t)g->leaf_count++;
        NanoLeaf* lf = &g->leaves[leaf_id];
        memset(lf, 0, sizeof(*lf));
        lf->origin[0] = ix & ~7;
        lf->origin[1] = iy & ~7;
        lf->origin[2] = iz & ~7;
        l->child_idx[l_off] = leaf_id;
        l->child_mask[l_off >> 6] |= (1ULL << (l_off & 63));
    }

    NanoLeaf* lf = &g->leaves[leaf_id];
    uint32_t vx = (uint32_t)(ix & 7);
    uint32_t vy = (uint32_t)(iy & 7);
    uint32_t vz = (uint32_t)(iz & 7);
    uint32_t v_off = (vx << 6) | (vy << 3) | vz;

    lf->value_mask[v_off >> 6] |= (1ULL << (v_off & 63));
    lf->density[v_off] = dens;
    lf->temp[v_off] = temp;
    if (dens > lf->max_density) lf->max_density = dens;

    if (ix < g->bbox_min[0]) g->bbox_min[0] = ix;
    if (iy < g->bbox_min[1]) g->bbox_min[1] = iy;
    if (iz < g->bbox_min[2]) g->bbox_min[2] = iz;
    if (ix + 1 > g->bbox_max[0]) g->bbox_max[0] = ix + 1;
    if (iy + 1 > g->bbox_max[1]) g->bbox_max[1] = iy + 1;
    if (iz + 1 > g->bbox_max[2]) g->bbox_max[2] = iz + 1;
}

void nanogrid_populate_plume(NanoGrid* g) {
    // Sparse turbulent fire/smoke plume + sculpted vortex ring in [0, 128)^3 index space
    for (int32_t z = 12; z < 116; ++z) {
        float fz = ((float)z - 64.0f) / 48.0f;
        for (int32_t y = 4; y < 124; ++y) {
            float fy = ((float)y - 4.0f) / 120.0f; // 0..1 height
            // Swirling plume spine
            float cx = 0.18f * sinf(fy * 5.2f);
            float cz = 0.16f * cosf(fy * 4.4f);
            float radius = 0.20f + 0.34f * fy;

            for (int32_t x = 12; x < 116; ++x) {
                float fx = ((float)x - 64.0f) / 48.0f;
                float dx = fx - cx;
                float dz = fz - cz;
                float radial = sqrtf(dx * dx + dz * dz);

                if (radial > radius + 0.35f) continue;

                float n1 = stb_perlin_fbm_noise3(fx * 3.2f, fy * 4.0f - 0.5f, fz * 3.2f, 2.0f, 0.5f, 3);
                float plume_sdf = (radius - radial) + 0.22f * n1;

                // Secondary vortex torus ring around y ~ 0.45
                float tr = sqrtf(fx * fx + fz * fz) - 0.58f;
                float ty = (fy - 0.46f) * 1.8f;
                float ring_sdf = 0.18f - sqrtf(tr * tr + ty * ty) + 0.10f * n1;

                float sdf = plume_sdf > ring_sdf ? plume_sdf : ring_sdf;
                if (sdf > 0.02f) {
                    float dens = clampf(sdf * 3.4f, 0.0f, 1.5f);
                    float temp = clampf((1.0f - fy * 0.85f) * (0.45f + 0.65f * n1 + 0.35f * (ring_sdf > 0.0f ? 1.0f : 0.0f)), 0.0f, 1.0f);
                    nanogrid_set_voxel(g, x, y, z, dens, temp);
                }
            }
        }
    }
}

int32_t nanogrid_probe(const NanoGrid* g, int32_t ix, int32_t iy, int32_t iz, int32_t* out_dim, float* out_dens, float* out_temp) {
    int32_t rx = ix & ~4095;
    int32_t ry = iy & ~4095;
    int32_t rz = iz & ~4095;

    const NanoUpper* u = NULL;
    for (uint32_t i = 0; i < g->root_count; ++i) {
        if (g->root_entries[i].rx == rx && g->root_entries[i].ry == ry && g->root_entries[i].rz == rz) {
            u = &g->uppers[g->root_entries[i].upper_idx];
            break;
        }
    }
    if (!u) { *out_dim = 4096; return 0; }

    uint32_t ux = (uint32_t)((ix >> 7) & 31);
    uint32_t uy = (uint32_t)((iy >> 7) & 31);
    uint32_t uz = (uint32_t)((iz >> 7) & 31);
    uint32_t u_off = (ux << 10) | (uy << 5) | uz;
    if (!((u->child_mask[u_off >> 6] >> (u_off & 63)) & 1ULL)) {
        *out_dim = 128;
        return 0;
    }

    int32_t lid = -1;
    uint32_t h = upper_hash(u_off);
    while (u->ht_keys[h] != -1) {
        if (u->ht_keys[h] == (int32_t)u_off) { lid = u->ht_vals[h]; break; }
        h = (h + 1u) & 511u;
    }
    if (lid < 0) { *out_dim = 128; return 0; }

    const NanoLower* l = &g->lowers[lid];
    uint32_t lx = (uint32_t)((ix >> 3) & 15);
    uint32_t ly = (uint32_t)((iy >> 3) & 15);
    uint32_t lz = (uint32_t)((iz >> 3) & 15);
    uint32_t l_off = (lx << 8) | (ly << 4) | lz;
    if (!((l->child_mask[l_off >> 6] >> (l_off & 63)) & 1ULL)) {
        *out_dim = 8;
        return 0;
    }

    int32_t leaf_id = l->child_idx[l_off];
    if (leaf_id < 0) { *out_dim = 8; return 0; }

    const NanoLeaf* lf = &g->leaves[leaf_id];
    uint32_t vx = (uint32_t)(ix & 7);
    uint32_t vy = (uint32_t)(iy & 7);
    uint32_t vz = (uint32_t)(iz & 7);
    uint32_t v_off = (vx << 6) | (vy << 3) | vz;

    *out_dim = 1;
    if (!((lf->value_mask[v_off >> 6] >> (v_off & 63)) & 1ULL)) {
        return 0;
    }
    *out_dens = lf->density[v_off];
    *out_temp = lf->temp[v_off];
    return 1;
}
