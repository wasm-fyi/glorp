#include "ritter.hpp"
#include "glorp_shim.h"
#include <math.h>

static inline float rand_signed(uint64_t *rng) {
    uint64_t u = glorp_splitmix64(rng) >> 40;
    return static_cast<float>(u) * (2.0f / 16777216.0f) - 1.0f;
}

static inline uint64_t mix_f32(uint64_t h, float v) {
    int64_t q = static_cast<int64_t>(floorf(v * 10000.0f + 0.5f));
    return glorp_fnv1a64_u64(h, static_cast<uint64_t>(q));
}

static void fill_ellipsoid_cloud(VertexAttrib *buf, size_t n, uint64_t *rng) {
    for (size_t i = 0; i < n; i++) {
        float x = rand_signed(rng) * 14.0f;
        float y = rand_signed(rng) * 5.5f;
        float z = rand_signed(rng) * 8.0f;
        // Rotate deterministically around Y and Z
        float rx = x * 0.8f - z * 0.6f + 3.5f;
        float rz = x * 0.6f + z * 0.8f - 2.0f;
        float ry = y * 0.9f + rx * 0.15f + 1.25f;
        buf[i].pos[0] = rx;
        buf[i].pos[1] = ry;
        buf[i].pos[2] = rz;
        buf[i].normal[0] = 0.0f; buf[i].normal[1] = 1.0f; buf[i].normal[2] = 0.0f;
        buf[i].uv[0] = 0.0f; buf[i].uv[1] = 0.0f;
        buf[i].rgba = static_cast<uint32_t>(i);
    }
}

static void fill_torus_knot_cloud(VertexAttrib *buf, size_t n, uint64_t *rng) {
    for (size_t i = 0; i < n; i++) {
        float t = static_cast<float>(i) / static_cast<float>(n) * 6.2831853f;
        float r = 6.0f + 2.4f * cosf(3.0f * t);
        float px = r * cosf(2.0f * t) + rand_signed(rng) * 0.8f;
        float py = r * sinf(2.0f * t) + rand_signed(rng) * 0.8f;
        float pz = 3.2f * sinf(3.0f * t) + rand_signed(rng) * 0.8f;
        buf[i].pos[0] = px - 5.0f;
        buf[i].pos[1] = py + 4.0f;
        buf[i].pos[2] = pz + 1.5f;
        buf[i].normal[0] = 1.0f; buf[i].normal[1] = 0.0f; buf[i].normal[2] = 0.0f;
        buf[i].uv[0] = t; buf[i].uv[1] = 0.5f;
        buf[i].rgba = 0xFF884422u;
    }
}

static void fill_needle_capsule_cloud(VertexAttrib *buf, size_t n, uint64_t *rng) {
    for (size_t i = 0; i < n; i++) {
        float s = rand_signed(rng) * 28.0f;
        float u = rand_signed(rng) * 1.2f;
        float v = rand_signed(rng) * 1.2f;
        buf[i].pos[0] = s * 0.57735f + u;
        buf[i].pos[1] = s * 0.57735f + v;
        buf[i].pos[2] = s * 0.57735f - u * 0.5f;
        buf[i].normal[0] = 0.0f; buf[i].normal[1] = 0.0f; buf[i].normal[2] = 1.0f;
        buf[i].uv[0] = s; buf[i].uv[1] = u;
        buf[i].rgba = 0x11223344u;
    }
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t rng = 0x5177E20020260007ULL;
    uint64_t acc = glorp_fnv1a64_init();

    constexpr size_t MAX_N = 6000;
    VertexAttrib *verts = static_cast<VertexAttrib *>(glorp_malloc(MAX_N * sizeof(VertexAttrib)));
    const size_t stride = sizeof(VertexAttrib);
    const uint8_t *base = reinterpret_cast<const uint8_t *>(verts);

    // Cloud 1: 6000 rotated ellipsoid vertices
    fill_ellipsoid_cloud(verts, 6000, &rng);
    BoundingSphere s1 = fit_ritter_sphere_strided(base, 6000, stride);
    if (!verify_sphere_containment(s1, base, 6000, stride)) return 0xDEAD0001ULL;
    acc = mix_f32(acc, s1.cx);
    acc = mix_f32(acc, s1.cy);
    acc = mix_f32(acc, s1.cz);
    acc = mix_f32(acc, s1.radius);
    acc = glorp_fnv1a64_u64(acc, static_cast<uint64_t>(s1.expansions));

    // Cloud 2: 5000 torus-knot vertices
    fill_torus_knot_cloud(verts, 5000, &rng);
    BoundingSphere s2 = fit_ritter_sphere_strided(base, 5000, stride);
    if (!verify_sphere_containment(s2, base, 5000, stride)) return 0xDEAD0002ULL;
    acc = mix_f32(acc, s2.cx);
    acc = mix_f32(acc, s2.cy);
    acc = mix_f32(acc, s2.cz);
    acc = mix_f32(acc, s2.radius);
    acc = glorp_fnv1a64_u64(acc, static_cast<uint64_t>(s2.extremal_a ^ s2.extremal_b));

    // Cloud 3: 4000 diagonal needle-capsule vertices
    fill_needle_capsule_cloud(verts, 4000, &rng);
    BoundingSphere s3 = fit_ritter_sphere_strided(base, 4000, stride);
    if (!verify_sphere_containment(s3, base, 4000, stride)) return 0xDEAD0003ULL;
    acc = mix_f32(acc, s3.cx);
    acc = mix_f32(acc, s3.cy);
    acc = mix_f32(acc, s3.cz);
    acc = mix_f32(acc, s3.radius);
    acc = glorp_fnv1a64_u64(acc, static_cast<uint64_t>(s3.expansions));

    return acc;
}
