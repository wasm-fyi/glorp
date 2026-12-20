#pragma once

#include <math.h>
#include <stddef.h>
#include <stdint.h>

namespace bsp {

struct Vec3 {
    float x, y, z;

    Vec3 operator+(const Vec3& o) const { return {x + o.x, y + o.y, z + o.z}; }
    Vec3 operator-(const Vec3& o) const { return {x - o.x, y - o.y, z - o.z}; }
    Vec3 operator*(float s) const { return {x * s, y * s, z * s}; }
};

inline float dot(const Vec3& a, const Vec3& b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

inline Vec3 cross(const Vec3& a, const Vec3& b) {
    return {
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x,
    };
}

inline float length(const Vec3& v) {
    return sqrtf(dot(v, v));
}

inline Vec3 normalize(const Vec3& v) {
    float len = length(v);
    if (len < 1e-7f) return {0.0f, 0.0f, 0.0f};
    float inv = 1.0f / len;
    return {v.x * inv, v.y * inv, v.z * inv};
}

struct BspPlane {
    Vec3 normal;
    float dist;
    int32_t type; // 0=X, 1=Y, 2=Z, 3=any
};

inline float plane_eval(const BspPlane& p, const Vec3& v) {
    return dot(p.normal, v) - p.dist;
}

struct BspNode {
    int32_t plane_idx;
    int32_t children[2]; // >= 0: node index; < 0: ~leaf index
    Vec3 mins;
    Vec3 maxs;
};

struct BspFace {
    uint16_t first_vert;
    uint16_t num_verts;
    uint16_t plane_idx;
    uint8_t material_id;
    uint8_t light_base;
    Vec3 normal;
};

static constexpr uint32_t MAX_PORTAL_VERTS = 12;

struct BspPortal {
    Vec3 verts[MAX_PORTAL_VERTS];
    uint16_t num_verts;
    int32_t leaf_front;
    int32_t leaf_back;
    uint16_t plane_idx;
    Vec3 center;
    float radius;
};

struct BspLeaf {
    int32_t contents; // 0 = empty, -1 = solid
    int32_t cluster;  // -1 if solid, >= 0 for empty visibility cluster
    Vec3 mins;
    Vec3 maxs;
    uint16_t first_face;
    uint16_t num_faces;
    uint16_t first_portal_ref;
    uint16_t num_portal_refs;
    int32_t vis_offset; // byte offset into compressed PVS stream
};

struct Winding {
    Vec3 p[16];
    uint32_t count;
};

} // namespace bsp
