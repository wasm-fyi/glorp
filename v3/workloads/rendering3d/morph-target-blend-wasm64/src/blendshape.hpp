#pragma once
#include <stdint.h>
#include <stddef.h>

struct Vec3 {
    float x, y, z;
};

struct FaceMesh {
    uint32_t vert_count;
    uint32_t tri_count;
    Vec3 *base_pos;
    Vec3 *base_norm;
    Vec3 *out_pos;
    Vec3 *out_norm;
    uint32_t *indices;
};

struct CsrBlendshapes {
    uint32_t num_targets;
    uint32_t nnz;
    uint32_t *row_offsets;  // length num_targets + 1
    uint32_t *vert_indices; // length nnz
    Vec3 *pos_deltas;       // length nnz
    Vec3 *norm_deltas;      // length nnz
};

void build_facial_base_mesh(FaceMesh *mesh);
void build_csr_blendshapes(const FaceMesh *mesh, CsrBlendshapes *csr);
void evaluate_blendshapes(FaceMesh *mesh, const CsrBlendshapes *csr, const float *weights);
uint64_t compute_mesh_topology_metrics(const FaceMesh *mesh);
