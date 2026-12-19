#ifndef VISBUF_HPP
#define VISBUF_HPP

#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

struct Vec2 {
    float x, y;
};

struct Vec3 {
    float x, y, z;
};

struct Vec4 {
    float x, y, z, w;
};

struct Vertex {
    float px, py, pz;
    float nx, ny, nz;
    float u, v;
};

struct MeshletInfo {
    uint32_t vertex_offset;
    uint32_t triangle_offset;
    uint32_t vertex_count;
    uint32_t triangle_count;
    uint32_t material_id;
};

struct InstanceData {
    float model[16];
    uint32_t meshlet_start;
    uint32_t meshlet_count;
    uint32_t material_id;
};

struct SceneData {
    static constexpr uint32_t MAX_VERTS = 4096;
    static constexpr uint32_t MAX_INDICES = 16384;
    static constexpr uint32_t MAX_MESHLETS = 256;
    static constexpr uint32_t MAX_MESHLET_VERTS = 8192;
    static constexpr uint32_t MAX_MESHLET_TRIS = 24576;

    Vertex *vertices;
    uint32_t vertex_count;

    uint32_t *indices;
    uint32_t index_count;

    MeshletInfo *meshlets;
    uint32_t meshlet_count;

    uint32_t *meshlet_vertices;
    uint8_t  *meshlet_triangles;

    InstanceData instances[4];
    uint32_t instance_count;

    /* Clip-space transformed vertices per instance (laid out sequentially) */
    Vec4 *clip_positions;
    Vec3 *world_positions;
    Vec3 *world_normals;
    uint32_t inst_vert_stride;

    /* Procedural mipmapped texture atlas: 4 materials x mips (128, 64, 32, 16) */
    uint8_t *tex_mips[4][4];
};

static inline uint32_t pack_vis_id(uint32_t inst_id, uint32_t meshlet_id, uint32_t tri_id) {
    return 0x80000000u | ((inst_id & 0x7Fu) << 24) | ((meshlet_id & 0x3FFu) << 14) | (tri_id & 0x3FFFu);
}

static inline void unpack_vis_id(uint32_t vis, uint32_t &inst_id, uint32_t &meshlet_id, uint32_t &tri_id) {
    inst_id    = (vis >> 24) & 0x7Fu;
    meshlet_id = (vis >> 14) & 0x3FFu;
    tri_id     = vis & 0x3FFFu;
}

void build_scene_and_meshlets(SceneData *sc);
void rasterize_visbuffer(const SceneData *sc, uint32_t *vis_buf, float *depth_buf, int width, int height,
                         uint64_t &out_tris_drawn, uint64_t &out_pixels_covered);
uint64_t shade_visbuffer_analytical(const SceneData *sc, const uint32_t *vis_buf, int width, int height,
                                    uint64_t &out_shaded_pixels, uint64_t &out_mip_accum);

#endif
