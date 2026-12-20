#ifndef SVO_H
#define SVO_H

#include <stdint.h>
#include <stdbool.h>

#define SVO_DEPTH 6
#define VOX_RES   64

/*
 * Packed 64-bit SVO node descriptor:
 *   bits  0..7 : valid_mask (non-empty child octants)
 *   bits  8..15: leaf_mask  (child octants that are terminal solid leaves)
 *   bits 16..47: first_child_idx (index into SvoTree.nodes)
 *   bits 48..63: packed RGB565 mip-LOD color
 */
typedef struct SvoNode {
    uint64_t descriptor;
    uint32_t lod_rgba;
} SvoNode;

typedef struct SvoTree {
    SvoNode *nodes;
    uint32_t node_count;
    uint32_t node_cap;
    uint32_t leaf_voxels;
} SvoTree;

typedef struct RayHit {
    bool hit;
    float t;
    float nx, ny, nz;
    uint32_t rgba;
    uint32_t steps;
    uint32_t lod_level;
} RayHit;

void svo_build_scene(SvoTree *tree);
RayHit svo_raycast(const SvoTree *tree, float ox, float oy, float oz, float dx, float dy, float dz, float cone_k);
void svo_render_view(const SvoTree *tree, uint32_t *fb_rgba, int w, int h, float eye_x, float eye_y, float eye_z, uint32_t *out_steps);

#endif
