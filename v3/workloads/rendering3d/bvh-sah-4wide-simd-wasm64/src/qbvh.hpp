#pragma once

#include "scene.hpp"

struct alignas(16) QBVHNode {
    float bminx[4];
    float bminy[4];
    float bminz[4];
    float bmaxx[4];
    float bmaxy[4];
    float bmaxz[4];
    int32_t children[4];
};

struct QBVH {
    QBVHNode* nodes;
    uint32_t node_count;
    uint32_t* tri_indices;
    uint32_t tri_count;
    float binary_sah_cost;
    float quad_sah_cost;
};

QBVH build_qbvh_sah(const Scene& scene);
