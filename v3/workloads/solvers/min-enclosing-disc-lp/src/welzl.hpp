#pragma once
#include <stddef.h>
#include <stdint.h>
#include <math.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"
#include "xxhash.h"

namespace welzl {

struct Pt2 {
    double x;
    double y;
};

struct Circle {
    double cx;
    double cy;
    double r;
    double r2;
    int32_t boundary_count;
};

struct Pt3 {
    double x;
    double y;
    double z;
};

struct Sphere {
    double cx;
    double cy;
    double cz;
    double r;
    double r2;
    int32_t boundary_count;
};

Circle min_enclosing_circle(Pt2 *pts, int32_t n, uint64_t seed, int32_t *out_updates);
bool verify_circle_simd(const Pt2 *pts, int32_t n, const Circle &c, double *out_max_d2);

Sphere min_enclosing_sphere(Pt3 *pts, int32_t n, uint64_t seed, int32_t *out_updates);
bool verify_sphere_simd(const Pt3 *pts, int32_t n, const Sphere &s, double *out_max_d2);

} // namespace welzl
