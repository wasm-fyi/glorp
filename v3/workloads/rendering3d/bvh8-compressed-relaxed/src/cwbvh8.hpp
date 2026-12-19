#pragma once

#include "bvh2_builder.hpp"

namespace bvh8 {

// 80-byte quantized compressed 8-wide BVH node (Ylitie-Karras-Laine / Embree CWBVH style)
struct alignas(16) CompressedBVH8Node {
    float px, py, pz;        // 12 B: local grid origin (parent AABB min)
    uint8_t ex, ey, ez;      //  3 B: IEEE-754 biased exponent for grid cell scale 2^(e-127)
    uint8_t imask;           //  1 B: bit s = 1 if slot s is internal node
    uint32_t child_base;     //  4 B: base index into nodes[] for internal children
    uint32_t tri_base;       //  4 B: base index into packets[] for leaf TriPacket4s
    uint8_t meta[8];         //  8 B: 0=empty, 0x80|ofs=internal child, 0x40|ofs=leaf TriPacket4
    uint8_t qlox[8];         //  8 B: 8-bit quantized child X min
    uint8_t qloy[8];         //  8 B: 8-bit quantized child Y min
    uint8_t qloz[8];         //  8 B: 8-bit quantized child Z min
    uint8_t qhix[8];         //  8 B: 8-bit quantized child X max
    uint8_t qhiy[8];         //  8 B: 8-bit quantized child Y max
    uint8_t qhiz[8];         //  8 B: 8-bit quantized child Z max
};
static_assert(sizeof(CompressedBVH8Node) == 80, "CompressedBVH8Node must be 80 bytes");

// 4-wide SOA triangle packet for relaxed-SIMD Möller-Trumbore intersection
struct alignas(16) TriPacket4 {
    float v0x[4], v0y[4], v0z[4];
    float e1x[4], e1y[4], e1z[4]; // v1 - v0
    float e2x[4], e2y[4], e2z[4]; // v2 - v0
    uint32_t tri_id[4];           // original scene triangle index (0xFFFFFFFF for unused lane)
    uint32_t count;               // 1..4
    uint32_t pad[3];
};

struct CWBVH8Stats {
    uint32_t node_count;
    uint32_t leaf_packet_count;
    uint32_t total_leaf_tris;
    uint32_t max_depth;
    uint32_t occupied_slots;
    float avg_branching;
    uint32_t compressed_bytes;
};

struct CWBVH8 {
    CompressedBVH8Node* nodes;
    uint32_t node_count;
    uint32_t node_cap;
    TriPacket4* packets;
    uint32_t packet_count;
    uint32_t packet_cap;
    CWBVH8Stats stats;
};

void build_cwbvh8(const Scene& scene, const BVH2& bvh2, CWBVH8* out);

} // namespace bvh8
