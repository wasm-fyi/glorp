#ifndef OCTREE_MESH_HPP
#define OCTREE_MESH_HPP

#include "amr_types.hpp"

namespace amr {

class OctreeMesh {
public:
    OctNode* nodes;
    uint32_t node_count;

    AmrLeafState leaves;

    AmrFace* faces;
    uint32_t face_count;
    uint32_t tjunction_count;

    // Fine-grid (32^3) acceleration lookup: maps finest voxel (fx, fy, fz) -> owning leaf_idx
    int32_t* fine_to_leaf;

    // Scratch buffers for WasmGC interop
    GcNodeDesc* gc_nodes;
    GcEdgeDesc* gc_edges;
    float* query_xyz;
    int32_t* query_leaves;

    void allocate();
    void build_initial_scene(float time_phase);
    void build_graded_octree_from_fields(
        const float* prev_phi_fine,
        const float* prev_u_fine,
        const float* prev_v_fine,
        const float* prev_w_fine,
        bool has_prev
    );
    void sample_to_fine_grid(
        float* phi_fine,
        float* u_fine,
        float* v_fine,
        float* w_fine
    ) const;

    void build_faces_and_tjunctions();
    uint32_t prepare_gc_descriptors(uint32_t* out_edge_count);

    float eval_initial_phi(float x, float y, float z, float phase) const;
    float eval_solid_phi(float x, float y, float z) const;
    int32_t find_leaf_cpu(float x, float y, float z) const;

private:
    int32_t alloc_node(int32_t parent, uint8_t level, uint16_t ix, uint16_t iy, uint16_t iz);
    void subdivide_node(int32_t idx);
    void enforce_2to1_grading();
    void collect_leaves_and_fine_map();
    int32_t find_node_at(uint8_t level, int32_t ix, int32_t iy, int32_t iz) const;
};

} // namespace amr

#endif // OCTREE_MESH_HPP
