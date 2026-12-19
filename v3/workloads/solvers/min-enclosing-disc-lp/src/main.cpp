#include "welzl.hpp"

namespace {

static inline uint64_t qd(double v, double scale) {
    double s = v * scale;
    return (uint64_t)(int64_t)(s >= 0.0 ? floor(s + 0.5) : ceil(s - 0.5));
}

static void gen_2d_corpus(int32_t kind, welzl::Pt2 *pts, int32_t n, uint64_t seed) {
    uint64_t rng = seed;
    for (int32_t i = 0; i < n; ++i) {
        double u1 = (double)(glorp_splitmix64(&rng) & 0xFFFFFFFFULL) / 4294967296.0;
        double u2 = (double)(glorp_splitmix64(&rng) & 0xFFFFFFFFULL) / 4294967296.0;
        if (kind == 0) {
            // Anisotropic cluster + outliers
            double ang = u1 * 6.283185307179586;
            double rad = 40.0 * sqrt(u2);
            pts[i] = welzl::Pt2{12.5 + rad * cos(ang) * 1.4, -7.25 + rad * sin(ang) * 0.7};
        } else if (kind == 1) {
            // Points near boundary shell (worst-case frequent updates)
            double ang = (double)i * 6.283185307179586 / (double)n + (u1 - 0.5) * 0.01;
            double rad = 100.0 + (u2 - 0.5) * 0.4;
            pts[i] = welzl::Pt2{-30.0 + rad * cos(ang), 45.0 + rad * sin(ang)};
        } else {
            // Multi-modal union of 3 discs
            int32_t cl = i % 3;
            double ox = (cl == 0) ? -25.0 : ((cl == 1) ? 30.0 : 4.0);
            double oy = (cl == 0) ? -10.0 : ((cl == 1) ? -5.0 : 38.0);
            double ang = u1 * 6.283185307179586;
            double rad = 22.0 * u2;
            pts[i] = welzl::Pt2{ox + rad * cos(ang), oy + rad * sin(ang)};
        }
    }
}

static void gen_3d_corpus(int32_t kind, welzl::Pt3 *pts, int32_t n, uint64_t seed) {
    uint64_t rng = seed;
    for (int32_t i = 0; i < n; ++i) {
        double u1 = (double)(glorp_splitmix64(&rng) & 0xFFFFFFFFULL) / 4294967296.0;
        double u2 = (double)(glorp_splitmix64(&rng) & 0xFFFFFFFFULL) / 4294967296.0;
        double u3 = (double)(glorp_splitmix64(&rng) & 0xFFFFFFFFULL) / 4294967296.0;
        double z = 2.0 * u1 - 1.0;
        double phi = u2 * 6.283185307179586;
        double rem_z = 1.0 - z * z;
        double xy = sqrt(rem_z > 0.0 ? rem_z : 0.0);
        if (kind == 0) {
            double rad = 50.0 * pow(u3, 1.0 / 3.0);
            pts[i] = welzl::Pt3{10.0 + rad * xy * cos(phi), -20.0 + rad * xy * sin(phi), 5.0 + rad * z};
        } else if (kind == 1) {
            // Spherical shell
            double rad = 75.0 + (u3 - 0.5) * 0.25;
            pts[i] = welzl::Pt3{-15.0 + rad * xy * cos(phi), 22.0 + rad * xy * sin(phi), -8.0 + rad * z};
        } else {
            // Elongated ellipsoid
            double rad = 35.0 * sqrt(u3);
            pts[i] = welzl::Pt3{2.0 * rad * xy * cos(phi), 0.8 * rad * xy * sin(phi), 1.3 * rad * z};
        }
    }
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    const int32_t N2 = 1500;
    const int32_t N3 = 1000;
    welzl::Pt2 *pts2 = (welzl::Pt2 *)glorp_malloc(sizeof(welzl::Pt2) * (size_t)N2);
    welzl::Pt3 *pts3 = (welzl::Pt3 *)glorp_malloc(sizeof(welzl::Pt3) * (size_t)N3);

    uint64_t h = glorp_fnv1a64_init();

    // 2D Minimum Enclosing Circle across 6 configurations (3 distributions x 2 seeds)
    for (int32_t kind = 0; kind < 3; ++kind) {
        for (int32_t rep = 0; rep < 2; ++rep) {
            uint64_t corp_seed = 0x123456789ABCDEF0ULL ^ ((uint64_t)kind * 0x9e3779b97f4a7c15ULL);
            gen_2d_corpus(kind, pts2, N2, corp_seed);
            int32_t updates = 0;
            welzl::Circle c = welzl::min_enclosing_circle(pts2, N2, 0xCAFEBABE0000ULL + (uint64_t)rep, &updates);
            double max_d2 = 0.0;
            if (!welzl::verify_circle_simd(pts2, N2, c, &max_d2)) {
                return 0xBAD20001ULL + (uint64_t)kind;
            }
            // Note: center & radius are invariant to permutation seed `rep`!
            uint64_t xxh = XXH64(&c, sizeof(double) * 3, (uint64_t)kind);
            h = glorp_fnv1a64_u64(h, qd(c.cx, 10000.0));
            h = glorp_fnv1a64_u64(h, qd(c.cy, 10000.0));
            h = glorp_fnv1a64_u64(h, qd(c.r, 10000.0));
            h = glorp_fnv1a64_u64(h, (uint64_t)c.boundary_count);
            h = glorp_fnv1a64_u64(h, (uint64_t)updates);
            h = glorp_fnv1a64_u64(h, xxh);
        }
    }

    // 3D Minimum Enclosing Sphere across 6 configurations
    for (int32_t kind = 0; kind < 3; ++kind) {
        for (int32_t rep = 0; rep < 2; ++rep) {
            uint64_t corp_seed = 0xFEDCBA9876543210ULL ^ ((uint64_t)kind * 0xbf58476d1ce4e5b9ULL);
            gen_3d_corpus(kind, pts3, N3, corp_seed);
            int32_t updates = 0;
            welzl::Sphere s = welzl::min_enclosing_sphere(pts3, N3, 0xBEEF12340000ULL + (uint64_t)rep, &updates);
            double max_d2 = 0.0;
            if (!welzl::verify_sphere_simd(pts3, N3, s, &max_d2)) {
                return 0xBAD30001ULL + (uint64_t)kind;
            }
            uint64_t xxh = XXH64(&s, sizeof(double) * 4, (uint64_t)kind);
            h = glorp_fnv1a64_u64(h, qd(s.cx, 10000.0));
            h = glorp_fnv1a64_u64(h, qd(s.cy, 10000.0));
            h = glorp_fnv1a64_u64(h, qd(s.cz, 10000.0));
            h = glorp_fnv1a64_u64(h, qd(s.r, 10000.0));
            h = glorp_fnv1a64_u64(h, (uint64_t)s.boundary_count);
            h = glorp_fnv1a64_u64(h, (uint64_t)updates);
            h = glorp_fnv1a64_u64(h, xxh);
        }
    }

    return h;
}
