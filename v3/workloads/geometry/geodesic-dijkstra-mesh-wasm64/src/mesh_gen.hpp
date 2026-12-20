#pragma once

#include <stdint.h>
#include <stddef.h>

struct Vec3 {
    float x;
    float y;
    float z;
};

struct CsrMeshGraph {
    uint32_t vertex_count;
    uint32_t index_count;
    uint32_t edge_count; // total directed CSR entries
    Vec3 *vertices;
    uint32_t *indices;
    uint32_t *row_ptr;   // length vertex_count + 1
    uint32_t *col_idx;   // length edge_count
    float *edge_len;     // length edge_count
};

CsrMeshGraph build_torus_mesh(uint32_t u_seg, uint32_t v_seg);
CsrMeshGraph build_terrain_mesh(uint32_t grid_n);
