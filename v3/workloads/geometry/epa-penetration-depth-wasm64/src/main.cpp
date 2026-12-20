#include "glorp_shim.h"
#include "shapes.hpp"
#include "gjk_epa.hpp"
#include "xxhash.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

static uint64_t quantize_f64(double v) {
    int64_t q = (int64_t)(v * 10000.0);
    return (uint64_t)q;
}

static double rand_range(uint64_t *rng, double lo, double hi) {
    uint64_t z = glorp_splitmix64(rng);
    double u = (double)((z >> 11) & 0x1FFFFFFFFFFFFFULL) / 9007199254740992.0;
    return lo + u * (hi - lo);
}

static ConvexShape make_test_shape(int kind, uint64_t *rng, Vec3 center) {
    Vec3 axis = {rand_range(rng, -1, 1), rand_range(rng, -1, 1), rand_range(rng, -1, 1)};
    double ang = rand_range(rng, 0.0, 6.2831853);
    Quat rot = quat_from_axis_angle(axis, ang);

    switch (kind % 5) {
    case 0:
        return {ShapeKind::Box, center, rot,
                {rand_range(rng, 1.2, 2.4), rand_range(rng, 1.2, 2.4), rand_range(rng, 1.2, 2.4)},
                0, nullptr};
    case 1:
        return {ShapeKind::Ellipsoid, center, rot,
                {rand_range(rng, 1.4, 2.6), rand_range(rng, 1.0, 2.0), rand_range(rng, 1.3, 2.5)},
                0, nullptr};
    case 2:
        return {ShapeKind::Capsule, center, rot,
                {rand_range(rng, 0.8, 1.5), rand_range(rng, 0.9, 1.9), 0.0},
                0, nullptr};
    case 3:
        return {ShapeKind::Cylinder, center, rot,
                {rand_range(rng, 1.0, 1.9), rand_range(rng, 1.0, 2.1), 0.0},
                0, nullptr};
    default:
        return make_random_polyhedron(48, center, rot, rand_range(rng, 1.5, 2.3), rng);
    }
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t rng = 0x243F6A8885A308D3ULL;
    uint64_t h = glorp_fnv1a64_init();
    int32_t overlapping_pairs = 0;

    for (int i = 0; i < 64; i++) {
        Vec3 cA = {rand_range(&rng, -0.6, 0.6), rand_range(&rng, -0.6, 0.6), rand_range(&rng, -0.6, 0.6)};
        Vec3 cB = {rand_range(&rng, -1.6, 1.6), rand_range(&rng, -1.6, 1.6), rand_range(&rng, -1.6, 1.6)};
        ConvexShape sA = make_test_shape(i, &rng, cA);
        ConvexShape sB = make_test_shape(i + 2, &rng, cB);

        EPAResult res = solve_gjk_epa(sA, sB);
        if (res.intersecting) {
            overlapping_pairs++;
            // Verify physical separation property: moving A along -normal (or B along +normal) by depth+eps separates them!
            ConvexShape sB_sep = sB;
            sB_sep.center = sB.center + res.normal * (res.depth + 2e-3);
            GJKSimplex sep_simp{};
            if (gjk_intersect(sA, sB_sep, &sep_simp)) {
                return 0xDEAD1000ULL | (uint64_t)i;
            }

            h = glorp_fnv1a64_u64(h, quantize_f64(res.depth));
            h = glorp_fnv1a64_u64(h, quantize_f64(res.normal.x));
            h = glorp_fnv1a64_u64(h, quantize_f64(res.normal.y));
            h = glorp_fnv1a64_u64(h, quantize_f64(res.normal.z));
            h = glorp_fnv1a64_u64(h, (uint64_t)res.epa_iters);
            h = glorp_fnv1a64_u64(h, (uint64_t)res.polytope_faces);
        }
    }

    if (overlapping_pairs < 20) {
        return 0xDEAD2000ULL | (uint64_t)overlapping_pairs;
    }
    h = glorp_fnv1a64_u64(h, (uint64_t)overlapping_pairs);
    return XXH64(&h, sizeof(h), 0x9E3779B97F4A7C15ULL);
}
