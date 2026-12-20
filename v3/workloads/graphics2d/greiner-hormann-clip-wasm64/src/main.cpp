#include "gh_clip.hpp"
#include "glorp_shim.h"
#define XXH_STATIC_LINKING_ONLY
#include "xxhash.h"

#include <math.h>
#include <stdint.h>

namespace {

static inline double d_abs(double v) { return v < 0.0 ? -v : v; }

static inline uint64_t quant_coord(double v) {
    double s = v * 10000.0;
    int64_t q = static_cast<int64_t>(s >= 0.0 ? s + 0.5 : s - 0.5);
    return static_cast<uint64_t>(q);
}

static uint64_t hash_result(XXH64_state_t* st, const gh::PolyResult& res) {
    uint32_t cnt = res.count;
    XXH64_update(st, &cnt, sizeof(cnt));
    for (uint32_t r = 0; r < res.count; ++r) {
        const gh::Ring& ring = res.rings[r];
        uint32_t n = ring.count;
        XXH64_update(st, &n, sizeof(n));
        for (uint32_t i = 0; i < n; ++i) {
            uint64_t qx = quant_coord(ring.pts[i].x);
            uint64_t qy = quant_coord(ring.pts[i].y);
            XXH64_update(st, &qx, sizeof(qx));
            XXH64_update(st, &qy, sizeof(qy));
        }
    }
    return 0;
}

static bool test_pair(XXH64_state_t* st,
                      const gh::Point* subj, uint32_t sn,
                      const gh::Point* clip, uint32_t cn) {
    double area_s = gh::ring_abs_area(subj, sn);
    double area_c = gh::ring_abs_area(clip, cn);

    gh::PolyResult r_int = gh::clip_polygons(subj, sn, clip, cn, gh::BoolOp::Intersect);
    gh::PolyResult r_uni = gh::clip_polygons(subj, sn, clip, cn, gh::BoolOp::Union);
    gh::PolyResult r_dif = gh::clip_polygons(subj, sn, clip, cn, gh::BoolOp::Diff);

    double a_int = gh::result_abs_area(r_int);
    double a_uni = gh::result_abs_area(r_uni);
    double a_dif = gh::result_abs_area(r_dif);

    // Inclusion-exclusion & partition conservation checks
    if (d_abs((a_int + a_dif) - area_s) > 0.25) return false;
    if (d_abs((area_s + area_c - a_int) - a_uni) > 0.25) return false;

    hash_result(st, r_int);
    hash_result(st, r_uni);
    hash_result(st, r_dif);
    return true;
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    XXH64_state_t st;
    XXH64_reset(&st, 0x4748504F4C590001ULL);

    // Case 1: Concave U-bracket vs diamond with vertex-on-edge & vertex-on-vertex degeneracies
    const gh::Point subj1[] = {
        {0.0, 0.0}, {10.0, 0.0}, {10.0, 10.0}, {7.0, 10.0},
        {7.0, 3.0}, {3.0, 3.0}, {3.0, 10.0}, {0.0, 10.0},
    };
    const gh::Point clip1[] = {
        {5.0, 0.0}, {12.0, 5.0}, {5.0, 10.0}, {-2.0, 5.0},
    };
    if (!test_pair(&st, subj1, 8, clip1, 4)) return 0xDEAD0001ULL;

    // Case 2: 8-pointed concave star vs shifted notched L-polygon with shared collinear boundary
    gh::Point star[16];
    for (int i = 0; i < 16; ++i) {
        double r = (i & 1) ? 4.2 : 11.0;
        double ang = static_cast<double>(i) * (3.14159265358979323846 / 8.0);
        star[i].x = 12.0 + r * cos(ang);
        star[i].y = 12.0 + r * sin(ang);
    }
    const gh::Point clip2[] = {
        {4.0, 4.0}, {20.0, 4.0}, {20.0, 10.0}, {13.0, 10.0},
        {13.0, 16.0}, {20.0, 16.0}, {20.0, 21.0}, {4.0, 21.0},
    };
    if (!test_pair(&st, star, 16, clip2, 8)) return 0xDEAD0002ULL;

    // Case 3: Interlocking comb teeth (collinear horizontal segments + vertex hits)
    const gh::Point comb_a[] = {
        {0.0, 0.0}, {18.0, 0.0}, {18.0, 12.0}, {14.0, 12.0},
        {14.0, 4.0}, {10.0, 4.0}, {10.0, 12.0}, {6.0, 12.0},
        {6.0, 4.0}, {2.0, 4.0}, {2.0, 12.0}, {0.0, 12.0},
    };
    const gh::Point comb_b[] = {
        {1.0, 2.0}, {17.0, 2.0}, {17.0, 14.0}, {12.0, 14.0},
        {12.0, 6.0}, {8.0, 6.0}, {8.0, 14.0}, {4.0, 14.0},
        {4.0, 6.0}, {1.0, 6.0},
    };
    if (!test_pair(&st, comb_a, 12, comb_b, 10)) return 0xDEAD0003ULL;

    // Case 4: Concave crescent vs tilted cross (vertex-on-edge intersections)
    const gh::Point crescent[] = {
        {0.0, 2.0}, {10.0, 0.0}, {14.0, 6.0}, {10.0, 12.0},
        {0.0, 10.0}, {6.0, 6.0},
    };
    const gh::Point cross[] = {
        {4.0, 1.0}, {8.0, 1.0}, {8.0, 4.0}, {12.0, 4.0},
        {12.0, 8.0}, {8.0, 8.0}, {8.0, 11.0}, {4.0, 11.0},
        {4.0, 8.0}, {1.0, 8.0}, {1.0, 4.0}, {4.0, 4.0},
    };
    if (!test_pair(&st, crescent, 6, cross, 12)) return 0xDEAD0004ULL;

    // Case 5: Contained polygon (zero intersections -> Diff produces outer + hole)
    const gh::Point outer[] = {
        {0.0, 0.0}, {20.0, 0.0}, {20.0, 20.0}, {0.0, 20.0},
    };
    const gh::Point inner[] = {
        {5.0, 5.0}, {15.0, 5.0}, {12.0, 12.0}, {15.0, 15.0}, {5.0, 15.0},
    };
    gh::PolyResult c_int = gh::clip_polygons(outer, 4, inner, 5, gh::BoolOp::Intersect);
    gh::PolyResult c_uni = gh::clip_polygons(outer, 4, inner, 5, gh::BoolOp::Union);
    gh::PolyResult c_dif = gh::clip_polygons(outer, 4, inner, 5, gh::BoolOp::Diff);
    if (c_int.count != 1 || c_uni.count != 1 || c_dif.count != 2) return 0xDEAD0005ULL;
    double dif_net = gh::ring_abs_area(c_dif.rings[0].pts, c_dif.rings[0].count) -
                     gh::ring_abs_area(c_dif.rings[1].pts, c_dif.rings[1].count);
    if (d_abs(dif_net - (gh::ring_abs_area(outer, 4) - gh::ring_abs_area(inner, 5))) > 0.01) {
        return 0xDEAD0006ULL;
    }
    hash_result(&st, c_int);
    hash_result(&st, c_uni);
    hash_result(&st, c_dif);

    return XXH64_digest(&st);
}
