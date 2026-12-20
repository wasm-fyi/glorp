#pragma once

#include "math3d.hpp"

struct Triangle {
    Vec3 v0;
    Vec3 e1;
    Vec3 e2;
    Vec3 normal;
    uint32_t mat_id;
};

struct Material {
    Vec3 albedo;
    float roughness;
    float metallic;
};

struct Scene {
    Triangle* tris;
    uint32_t tri_count;
    Material* mats;
    uint32_t mat_count;
    uint32_t unique_verts;
};

Scene build_scene_with_meshopt();
