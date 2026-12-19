#include "svo.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

static inline uint32_t pack_rgba_u8(uint32_t r, uint32_t g, uint32_t b) {
    if (r > 255u) r = 255u;
    if (g > 255u) g = 255u;
    if (b > 255u) b = 255u;
    return (0xFFu << 24) | (b << 16) | (g << 8) | r;
}

static inline uint16_t pack_rgb565(uint32_t rgba) {
    uint32_t r = (rgba & 0xFFu) >> 3;
    uint32_t g = ((rgba >> 8) & 0xFFu) >> 2;
    uint32_t b = ((rgba >> 16) & 0xFFu) >> 3;
    return (uint16_t)((r << 11) | (g << 5) | b);
}

static uint32_t eval_csg_voxel(int vx, int vy, int vz) {
    float x = ((float)vx + 0.5f) / (float)VOX_RES;
    float y = ((float)vy + 0.5f) / (float)VOX_RES;
    float z = ((float)vz + 0.5f) / (float)VOX_RES;

    // 1. Undulating terraced terrain floor
    float terrain_h = 0.16f + 0.06f * sinf(x * 7.5f) * cosf(z * 6.5f);
    if (y < terrain_h) {
        uint32_t g = (uint32_t)(105.0f + 50.0f * (y / 0.25f));
        return pack_rgba_u8(62u, g, 54u);
    }

    // 2. Central stepped monument plinth
    float dx = fabsf(x - 0.5f);
    float dz = fabsf(z - 0.5f);
    float cheb = dx > dz ? dx : dz;
    if (y < 0.30f && cheb < 0.34f - (y - 0.14f) * 0.45f) {
        return pack_rgba_u8(192u, 184u, 170u);
    }

    // 3. Vaulted cross-arches (hollow box minus cylindrical tunnels)
    if (dx < 0.26f && dz < 0.26f && y >= 0.28f && y < 0.62f) {
        float tunnel_x = sqrtf((y - 0.30f) * (y - 0.30f) + dz * dz);
        float tunnel_z = sqrtf((y - 0.30f) * (y - 0.30f) + dx * dx);
        if (tunnel_x > 0.14f && tunnel_z > 0.14f) {
            uint32_t shade = (uint32_t)(175.0f + 45.0f * y);
            return pack_rgba_u8(shade, shade - 14u, shade - 32u);
        }
    }

    // 4. Floating carved sphere inside/above temple
    float sx = x - 0.5f, sy = y - 0.72f, sz = z - 0.5f;
    float d_sph = sqrtf(sx * sx + sy * sy + sz * sz);
    if (d_sph < 0.16f && d_sph > 0.06f) {
        return pack_rgba_u8(215u, 132u, 58u);
    }

    // 5. Four corner pillars
    float px = fabsf(fabsf(x - 0.5f) - 0.33f);
    float pz = fabsf(fabsf(z - 0.5f) - 0.33f);
    if (px < 0.045f && pz < 0.045f && y >= 0.14f && y < 0.56f) {
        return pack_rgba_u8(140u, 152u, 174u);
    }

    return 0u;
}

static uint32_t alloc_node(SvoTree *tree) {
    if (tree->node_count >= tree->node_cap) {
        tree->node_cap *= 2u;
        tree->nodes = (SvoNode *)glorp_realloc(tree->nodes, tree->node_cap * sizeof(SvoNode));
    }
    uint32_t idx = tree->node_count++;
    tree->nodes[idx].descriptor = 0ULL;
    tree->nodes[idx].lod_rgba = 0u;
    return idx;
}

static uint32_t build_recursive(
    SvoTree *tree,
    const uint32_t *grid,
    uint32_t node_idx,
    int x0, int y0, int z0,
    int size,
    int depth
) {
    if (depth == SVO_DEPTH - 1) {
        // Parent of 2x2x2 leaves (size == 2)
        uint8_t valid_mask = 0;
        uint8_t leaf_mask = 0;
        uint32_t r_sum = 0, g_sum = 0, b_sum = 0, cnt = 0;

        // Allocate leaf storage nodes for non-empty children so color lookup is uniform
        uint32_t child_colors[8];
        for (int oct = 0; oct < 8; oct++) {
            int cx = x0 + ((oct & 1) ? 1 : 0);
            int cy = y0 + ((oct & 2) ? 1 : 0);
            int cz = z0 + ((oct & 4) ? 1 : 0);
            uint32_t col = grid[(cz * VOX_RES + cy) * VOX_RES + cx];
            child_colors[oct] = col;
            if (col != 0u) {
                valid_mask |= (uint8_t)(1u << oct);
                leaf_mask |= (uint8_t)(1u << oct);
                r_sum += col & 0xFFu;
                g_sum += (col >> 8) & 0xFFu;
                b_sum += (col >> 16) & 0xFFu;
                cnt++;
                tree->leaf_voxels++;
            }
        }
        if (cnt == 0u) return 0u;

        uint32_t first_child = tree->node_count;
        for (int oct = 0; oct < 8; oct++) {
            if (valid_mask & (1u << oct)) {
                uint32_t ci = alloc_node(tree);
                tree->nodes[ci].lod_rgba = child_colors[oct];
                tree->nodes[ci].descriptor = ((uint64_t)pack_rgb565(child_colors[oct]) << 48);
            }
        }

        uint32_t avg = pack_rgba_u8(r_sum / cnt, g_sum / cnt, b_sum / cnt);
        tree->nodes[node_idx].lod_rgba = avg;
        tree->nodes[node_idx].descriptor =
            (uint64_t)valid_mask |
            ((uint64_t)leaf_mask << 8) |
            ((uint64_t)first_child << 16) |
            ((uint64_t)pack_rgb565(avg) << 48);
        return avg;
    }

    int half = size >> 1;
    uint8_t valid_mask = 0;
    uint8_t leaf_mask = 0;
    uint32_t sub_idxs[8];
    uint32_t sub_cols[8];
    int sub_cnt = 0;

    // Pre-check which child octants contain at least one solid voxel
    for (int oct = 0; oct < 8; oct++) {
        int ox = x0 + ((oct & 1) ? half : 0);
        int oy = y0 + ((oct & 2) ? half : 0);
        int oz = z0 + ((oct & 4) ? half : 0);
        bool any = false;
        bool all_same = true;
        uint32_t first_col = grid[(oz * VOX_RES + oy) * VOX_RES + ox];
        for (int dz = 0; dz < half && (!any || all_same); dz++) {
            for (int dy = 0; dy < half && (!any || all_same); dy++) {
                const uint32_t *row = &grid[((oz + dz) * VOX_RES + (oy + dy)) * VOX_RES + ox];
                for (int dx = 0; dx < half; dx++) {
                    uint32_t c = row[dx];
                    if (c != 0u) any = true;
                    if (c != first_col) all_same = false;
                }
            }
        }
        if (any) {
            valid_mask |= (uint8_t)(1u << oct);
            if (all_same) leaf_mask |= (uint8_t)(1u << oct);
            sub_cols[oct] = first_col;
            sub_cnt++;
        } else {
            sub_cols[oct] = 0u;
        }
    }

    if (sub_cnt == 0) return 0u;

    // Allocate contiguous block of valid child nodes (Laine-Karras child pointer layout!)
    uint32_t first_child = tree->node_count;
    for (int oct = 0; oct < 8; oct++) {
        if (valid_mask & (1u << oct)) {
            sub_idxs[oct] = alloc_node(tree);
        } else {
            sub_idxs[oct] = 0u;
        }
    }

    uint32_t r_sum = 0, g_sum = 0, b_sum = 0, cnt = 0;
    for (int oct = 0; oct < 8; oct++) {
        if (!(valid_mask & (1u << oct))) continue;
        uint32_t avg_c;
        if (leaf_mask & (1u << oct)) {
            avg_c = sub_cols[oct];
            tree->nodes[sub_idxs[oct]].lod_rgba = avg_c;
            tree->nodes[sub_idxs[oct]].descriptor = ((uint64_t)pack_rgb565(avg_c) << 48);
            tree->leaf_voxels += (uint32_t)(half * half * half);
        } else {
            int ox = x0 + ((oct & 1) ? half : 0);
            int oy = y0 + ((oct & 2) ? half : 0);
            int oz = z0 + ((oct & 4) ? half : 0);
            avg_c = build_recursive(tree, grid, sub_idxs[oct], ox, oy, oz, half, depth + 1);
        }
        r_sum += avg_c & 0xFFu;
        g_sum += (avg_c >> 8) & 0xFFu;
        b_sum += (avg_c >> 16) & 0xFFu;
        cnt++;
    }

    uint32_t avg = pack_rgba_u8(r_sum / cnt, g_sum / cnt, b_sum / cnt);
    tree->nodes[node_idx].lod_rgba = avg;
    tree->nodes[node_idx].descriptor =
        (uint64_t)valid_mask |
        ((uint64_t)leaf_mask << 8) |
        ((uint64_t)first_child << 16) |
        ((uint64_t)pack_rgb565(avg) << 48);
    return avg;
}

void svo_build_scene(SvoTree *tree) {
    uint32_t *grid = (uint32_t *)glorp_malloc((size_t)(VOX_RES * VOX_RES * VOX_RES) * sizeof(uint32_t));
    for (int z = 0; z < VOX_RES; z++) {
        for (int y = 0; y < VOX_RES; y++) {
            for (int x = 0; x < VOX_RES; x++) {
                grid[(z * VOX_RES + y) * VOX_RES + x] = eval_csg_voxel(x, y, z);
            }
        }
    }

    tree->node_cap = 32768u;
    tree->node_count = 0u;
    tree->leaf_voxels = 0u;
    tree->nodes = (SvoNode *)glorp_malloc(tree->node_cap * sizeof(SvoNode));

    uint32_t root = alloc_node(tree);
    build_recursive(tree, grid, root, 0, 0, 0, VOX_RES, 0);
    glorp_free(grid);
}
