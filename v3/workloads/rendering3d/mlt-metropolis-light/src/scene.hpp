#pragma once

#include "vec3.hpp"

namespace mlt {

enum class MatType : uint8_t {
    Diffuse = 0,
    Conductor = 1,
    Dielectric = 2,
    Emissive = 3,
};

struct Material {
    MatType type;
    Vec3 albedo;
    Vec3 emission;
    float ior;
    float roughness;
};

struct BoxPrim {
    Vec3 bmin;
    Vec3 bmax;
    uint32_t mat_id;
};

struct SpherePrim {
    Vec3 center;
    float radius;
    uint32_t mat_id;
};

struct HitInfo {
    bool hit;
    float t;
    Vec3 pos;
    Vec3 normal;
    uint32_t mat_id;
    bool is_keyhole_panel;
};

struct Scene {
    static constexpr uint32_t kMaxBoxes = 16;
    static constexpr uint32_t kMaxSpheres = 6;
    static constexpr uint32_t kMaxMats = 12;

    BoxPrim boxes[kMaxBoxes];
    uint32_t num_boxes;
    SpherePrim spheres[kMaxSpheres];
    uint32_t num_spheres;
    Material mats[kMaxMats];
    uint32_t num_mats;

    // Area light inside the rear keyhole chamber
    Vec3 light_min;
    Vec3 light_max;
    uint32_t light_mat_id;
};

void build_keyhole_caustic_scene(Scene* scene);
HitInfo intersect_scene(const Scene& scene, const Ray& ray, float tmax = 1e20f);
bool occluded(const Scene& scene, const Vec3& p, const Vec3& dir, float dist);
Vec3 sample_light_point(const Scene& scene, float u1, float u2, Vec3* out_normal, float* out_area);

} // namespace mlt
