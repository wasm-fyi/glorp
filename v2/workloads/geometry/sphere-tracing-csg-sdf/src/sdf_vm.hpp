#pragma once

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

enum SdfOp : uint8_t {
    OP_SPHERE = 1,
    OP_ROUND_BOX,
    OP_TORUS,
    OP_CYLINDER_Y,
    OP_CAPSULE,
    OP_PLANE_Y,
    OP_OCTAHEDRON,
    OP_PUSH_TRANS,
    OP_PUSH_ROT_Y,
    OP_PUSH_ROT_X,
    OP_POP_XFORM,
    OP_ONION,
    OP_UNION,
    OP_INTERSECT,
    OP_SUBTRACT,
    OP_SMOOTH_UNION,
    OP_SMOOTH_SUBTRACT,
};

struct alignas(16) SdfInstr {
    SdfOp op;
    uint8_t pad[3];
    float p[4];
};

struct Vec3x4 {
    v128_t x;
    v128_t y;
    v128_t z;
};

struct RayPacket4 {
    Vec3x4 orig;
    Vec3x4 dir;
};

struct TracePacketResult {
    v128_t t;
    v128_t dist;
    v128_t hit_mask; // i32x4 all-ones on hit, 0 on miss
    uint32_t steps_sum;
};

struct SdfProgram {
    SdfInstr* code;
    size_t len;
    size_t cap;

    void push(SdfOp op, float p0 = 0.0f, float p1 = 0.0f, float p2 = 0.0f, float p3 = 0.0f);
};

SdfProgram build_csg_scene();
v128_t eval_rpn_sdf4(const SdfProgram& prog, const Vec3x4& p);
TracePacketResult trace_packet_enhanced(const SdfProgram& prog, const RayPacket4& ray, float t_max, float pixel_radius);
Vec3x4 estimate_normal4(const SdfProgram& prog, const Vec3x4& p, float eps);
v128_t soft_shadow4(const SdfProgram& prog, const Vec3x4& ro, const Vec3x4& rd, float t_min, float t_max, float k);
v128_t ambient_occlusion4(const SdfProgram& prog, const Vec3x4& p, const Vec3x4& n);
