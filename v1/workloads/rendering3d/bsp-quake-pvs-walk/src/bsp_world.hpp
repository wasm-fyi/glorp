#pragma once

#include "bsp_types.hpp"

namespace bsp {

static constexpr int32_t CONTENTS_EMPTY = 0;
static constexpr int32_t CONTENTS_SOLID = -1;

static constexpr uint32_t MAX_PLANES = 512;
static constexpr uint32_t MAX_NODES = 512;
static constexpr uint32_t MAX_LEAVES = 512;
static constexpr uint32_t MAX_FACES = 2048;
static constexpr uint32_t MAX_FACE_VERTS = 10240;
static constexpr uint32_t MAX_PORTALS = 1024;
static constexpr uint32_t MAX_PORTAL_REFS = 2048;
static constexpr uint32_t MAX_VIS_BYTES = 16384;

struct BspWorld {
    BspPlane* planes;
    uint32_t num_planes;

    BspNode* nodes;
    uint32_t num_nodes;

    BspLeaf* leaves;
    uint32_t num_leaves;
    uint32_t num_clusters;

    BspFace* faces;
    uint32_t num_faces;

    Vec3* face_verts;
    uint32_t num_face_verts;

    BspPortal* portals;
    uint32_t num_portals;

    uint16_t* leaf_portal_refs;
    uint32_t num_portal_refs;

    uint8_t* vis_data;
    uint32_t vis_data_len;
    uint32_t vis_row_bytes;

    // Uncompressed PVS matrix (num_clusters * vis_row_bytes) for verification
    uint8_t* raw_pvs;
};

// Procedural solid brush defining walls, floors, ceilings, pillars, and doorways
struct BrushBox {
    Vec3 mins;
    Vec3 maxs;
    uint8_t material_id;
};

BspWorld* build_quake_arena_bsp();
int32_t find_leaf(const BspWorld* world, const Vec3& pos);
uint32_t decompress_vis(const BspWorld* world, int32_t cluster, uint8_t* out_mask);
bool pvs_test_cluster(const uint8_t* pvs_mask, int32_t cluster);

} // namespace bsp
