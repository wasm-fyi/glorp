#pragma once

#include "math3d.hpp"

namespace bvh8 {

enum MaterialType : uint8_t {
    MAT_DIFFUSE = 0,
    MAT_METAL = 1,
    MAT_COATED = 2,
    MAT_EMISSIVE = 3
};

struct Material {
    Vec3 albedo;
    Vec3 emission;
    float roughness;
    float ior;
    MaterialType type;
};

struct Vertex {
    float px, py, pz;
    float nx, ny, nz;
    float u, v;
};

struct Triangle {
    Vec3 v0, v1, v2;
    Vec3 n0, n1, n2;
    uint16_t mat_id;
    uint16_t meshlet_id;
};

struct SceneStats {
    uint32_t raw_vertices;
    uint32_t opt_vertices;
    uint32_t triangle_count;
    uint32_t meshlet_count;
    float avg_cluster_radius;
};

struct Scene {
    Triangle* tris;
    uint32_t tri_count;
    Material* materials;
    uint32_t mat_count;
    AABB bounds;
    SceneStats stats;
};

void build_scene(Scene* out);

} // namespace bvh8
