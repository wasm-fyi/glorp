#ifndef RITTER_HPP
#define RITTER_HPP

#include <stddef.h>
#include <stdint.h>

struct VertexAttrib {
    float pos[3];
    float normal[3];
    float uv[2];
    uint32_t rgba;
};

struct BoundingSphere {
    float cx, cy, cz;
    float radius;
    size_t extremal_a;
    size_t extremal_b;
    size_t expansions;
};

BoundingSphere fit_ritter_sphere_strided(const uint8_t *base, size_t count, size_t stride_bytes);
bool verify_sphere_containment(const BoundingSphere &s, const uint8_t *base, size_t count, size_t stride_bytes);

#endif // RITTER_HPP
