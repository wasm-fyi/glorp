#pragma once

#include "mesh_gen.hpp"
#include <stdint.h>

struct GeodesicResult {
    uint32_t farthest_vertex;
    uint32_t relaxed_edges;
    uint32_t path_hops;
    uint32_t relaxation_violations;
    float max_distance;
    float path_length;
    float *distances;
    uint32_t *parents;
    uint32_t *landmarks;
    uint32_t landmark_count;
};

GeodesicResult solve_geodesic_fps(const CsrMeshGraph &mesh, uint32_t seed_vertex, uint32_t k_landmarks);
