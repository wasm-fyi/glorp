#pragma once

#include "qbvh.hpp"

struct Ray {
    Vec3 origin;
    Vec3 dir;
    float tmin;
    float tmax;
};

struct HitInfo {
    float t;
    float u;
    float v;
    uint32_t tri_id;
    bool hit;
};

struct RenderResult {
    uint8_t* rgb;
    uint32_t width;
    uint32_t height;
    uint32_t primary_hits;
    uint32_t shadow_hits;
    uint64_t aabb_tests;
    uint64_t tri_tests;
};

HitInfo trace_qbvh_closest(const Scene& scene, const QBVH& qbvh, const Ray& ray, uint64_t& aabb_tests, uint64_t& tri_tests);
bool trace_qbvh_occluded(const Scene& scene, const QBVH& qbvh, const Ray& ray, uint64_t& aabb_tests, uint64_t& tri_tests);
RenderResult render_qbvh_scene(const Scene& scene, const QBVH& qbvh, uint32_t width, uint32_t height);
