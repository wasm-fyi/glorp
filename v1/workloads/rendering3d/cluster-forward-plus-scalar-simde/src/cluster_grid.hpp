#pragma once

#include "math3d.hpp"

constexpr uint32_t CLUSTER_X = 16;
constexpr uint32_t CLUSTER_Y = 8;
constexpr uint32_t CLUSTER_Z = 24;
constexpr uint32_t NUM_CLUSTERS = CLUSTER_X * CLUSTER_Y * CLUSTER_Z; // 3072
constexpr uint32_t NUM_SOA4 = NUM_CLUSTERS / 4; // 768
constexpr uint32_t MAX_LIGHTS = 288;
constexpr uint32_t BITSET_WORDS = (MAX_LIGHTS + 31) / 32; // 9

struct alignas(16) ClusterSOA4 {
    float minx[4];
    float miny[4];
    float minz[4];
    float maxx[4];
    float maxy[4];
    float maxz[4];
};

enum LightType : uint8_t {
    LIGHT_POINT = 0,
    LIGHT_SPOT = 1,
};

struct Light {
    Vec3 view_pos;
    float radius;
    Vec3 view_dir;   // normalized direction light points (for spots)
    float cos_outer; // cos(outer_angle)
    Vec3 color;
    float cos_inner; // cos(inner_angle)
    LightType type;
};

struct ClusterSpan {
    uint32_t offset;
    uint32_t count;
};

struct ClusterGrid {
    ClusterSOA4* soa4;
    ClusterSpan* spans;
    uint16_t* light_indices;
    uint32_t total_binned_refs;
    uint32_t non_empty_clusters;
    uint32_t max_cluster_lights;
    float z_near;
    float z_far;
    float slice_scale;
    float slice_bias;
};

Light* generate_scene_lights(const Camera& cam, uint32_t& out_count);
ClusterGrid build_and_cull_clusters(const Camera& cam, const Light* lights, uint32_t light_count);
