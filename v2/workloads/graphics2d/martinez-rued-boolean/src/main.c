#include "sweep.h"
#include "glorp_shim.h"
#define XXH_STATIC_LINKING_ONLY
#include "xxhash.h"

#include <math.h>
#include <stdint.h>

static inline double d_abs(double v) { return v < 0.0 ? -v : v; }

static inline uint64_t quant_f64(double v) {
    double s = v * 10000.0;
    int64_t q = (int64_t)(s >= 0.0 ? s + 0.5 : s - 0.5);
    return (uint64_t)q;
}

/* Sum absolute ring areas minus hole areas? Note: connect_contours emits rings;
   for polygons with holes, compute net area via even-odd containment or signed area!
   Wait: since connect_contours doesn't guarantee hole winding, we compute ring area
   using point-in-ring parity across rings in the same polygon! */
static bool pt_in_ring(MrPoint p, const MrRing *ring) {
    bool inside = false;
    for (uint32_t i = 0; i < ring->count; i++) {
        uint32_t j = (i + 1u == ring->count) ? 0u : i + 1u;
        MrPoint a = ring->pts[i];
        MrPoint b = ring->pts[j];
        if (((a.y <= p.y) && (b.y > p.y)) || ((b.y <= p.y) && (a.y > p.y))) {
            double x_int = a.x + (p.y - a.y) * (b.x - a.x) / (b.y - a.y);
            if (p.x < x_int) inside = !inside;
        }
    }
    return inside;
}

static double poly_abs_area_with_holes(const MrPolygon *poly) {
    double total = 0.0;
    for (uint32_t r = 0; r < poly->count; r++) {
        const MrRing *ring = &poly->rings[r];
        double a = 0.0;
        for (uint32_t i = 0; i < ring->count; i++) {
            uint32_t j = (i + 1u == ring->count) ? 0u : i + 1u;
            a += ring->pts[i].x * ring->pts[j].y - ring->pts[j].x * ring->pts[i].y;
        }
        double abs_a = 0.5 * d_abs(a);
        /* Pick an interior probe near edge 0->1 midpoint nudged along signed inward normal */
        MrPoint p0 = ring->pts[0], p1 = ring->pts[1];
        double ex = p1.x - p0.x, ey = p1.y - p0.y;
        double elen = sqrt(ex * ex + ey * ey);
        double sign = (a >= 0.0) ? 1.0 : -1.0;
        MrPoint probe = {
            0.5 * (p0.x + p1.x) + (elen > 1e-9 ? (-ey / elen) * sign * 1e-4 : 0.0),
            0.5 * (p0.y + p1.y) + (elen > 1e-9 ? (ex / elen) * sign * 1e-4 : 0.0)
        };
        int depth = 0;
        for (uint32_t k = 0; k < poly->count; k++) {
            if (k == r) continue;
            if (pt_in_ring(probe, &poly->rings[k])) depth++;
        }
        total += (depth & 1) ? -abs_a : abs_a;
    }
    return d_abs(total);
}

static void hash_poly(XXH64_state_t *st, const MrPolygon *poly) {
    XXH64_update(st, &poly->count, sizeof(poly->count));
    for (uint32_t r = 0; r < poly->count; r++) {
        uint32_t n = poly->rings[r].count;
        XXH64_update(st, &n, sizeof(n));
        for (uint32_t i = 0; i < n; i++) {
            uint64_t qx = quant_f64(poly->rings[r].pts[i].x);
            uint64_t qy = quant_f64(poly->rings[r].pts[i].y);
            XXH64_update(st, &qx, sizeof(qx));
            XXH64_update(st, &qy, sizeof(qy));
        }
    }
}

static uint64_t verify_all_ops(XXH64_state_t *st, const MrPolygon *subj, const MrPolygon *clip) {
    double as = poly_abs_area_with_holes(subj);
    double ac = poly_abs_area_with_holes(clip);

    MrPolygon p_int = mr_boolean_op(subj, clip, MR_INTERSECT);
    MrPolygon p_uni = mr_boolean_op(subj, clip, MR_UNION);
    MrPolygon p_dif = mr_boolean_op(subj, clip, MR_DIFF);
    MrPolygon p_xor = mr_boolean_op(subj, clip, MR_XOR);

    double a_int = poly_abs_area_with_holes(&p_int);
    double a_uni = poly_abs_area_with_holes(&p_uni);
    double a_dif = poly_abs_area_with_holes(&p_dif);
    double a_xor = poly_abs_area_with_holes(&p_xor);

    if (d_abs((a_int + a_dif) - as) > 0.05) return 0xDEAD0010ULL;
    if (d_abs((as + ac - a_int) - a_uni) > 0.05) return 0xDEAD0020ULL;
    if (d_abs((a_uni - a_int) - a_xor) > 0.05) return 0xDEAD0030ULL;

    hash_poly(st, &p_int);
    hash_poly(st, &p_uni);
    hash_poly(st, &p_dif);
    hash_poly(st, &p_xor);
    return 0;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    XXH64_state_t st;
    XXH64_reset(&st, 0x4D52424F4F4C0001ULL);

    /* Case 1: Plate with square hole vs overlapping rotated diamond with hole */
    MrPoint s1_outer[] = {{0.0, 0.0}, {20.0, 0.0}, {20.0, 20.0}, {0.0, 20.0}};
    MrPoint s1_hole[]  = {{6.0, 6.0}, {6.0, 14.0}, {14.0, 14.0}, {14.0, 6.0}};
    MrRing  s1_rings[] = {{s1_outer, 4}, {s1_hole, 4}};
    MrPolygon subj1    = {s1_rings, 2};

    MrPoint c1_outer[] = {{10.0, -2.0}, {24.0, 10.0}, {10.0, 22.0}, {-4.0, 10.0}};
    MrPoint c1_hole[]  = {{10.0, 5.0}, {6.0, 10.0}, {10.0, 15.0}, {14.0, 10.0}};
    MrRing  c1_rings[] = {{c1_outer, 4}, {c1_hole, 4}};
    MrPolygon clip1    = {c1_rings, 2};

    uint64_t err1 = verify_all_ops(&st, &subj1, &clip1);
    if (err1 != 0) return err1;

    /* Case 2: Adjacent squares sharing a collinear edge + overlapping L-shape */
    MrPoint s2_outer[] = {{0.0, 0.0}, {10.0, 0.0}, {10.0, 10.0}, {0.0, 10.0}};
    MrRing  s2_rings[] = {{s2_outer, 4}};
    MrPolygon subj2    = {s2_rings, 1};

    MrPoint c2_outer[] = {{10.0, 0.0}, {20.0, 0.0}, {20.0, 12.0}, {5.0, 12.0}, {5.0, 6.0}, {10.0, 6.0}};
    MrRing  c2_rings[] = {{c2_outer, 6}};
    MrPolygon clip2    = {c2_rings, 1};

    if (verify_all_ops(&st, &subj2, &clip2) != 0) return 0xDEAD0002ULL;

    /* Case 3: 10-pointed concave star vs concentric notched ring with hole */
    MrPoint star[20];
    for (int i = 0; i < 20; i++) {
        double r = (i & 1) ? 5.5 : 14.0;
        double ang = (double)i * (3.14159265358979323846 / 10.0);
        star[i].x = 15.0 + r * cos(ang);
        star[i].y = 15.0 + r * sin(ang);
    }
    MrRing s3_rings[] = {{star, 20}};
    MrPolygon subj3   = {s3_rings, 1};

    MrPoint c3_outer[] = {{4.0, 4.0}, {26.0, 4.0}, {26.0, 26.0}, {4.0, 26.0}};
    MrPoint c3_hole[]  = {{10.0, 10.0}, {10.0, 20.0}, {20.0, 20.0}, {20.0, 10.0}};
    MrRing c3_rings[]  = {{c3_outer, 4}, {c3_hole, 4}};
    MrPolygon clip3    = {c3_rings, 2};

    if (verify_all_ops(&st, &subj3, &clip3) != 0) return 0xDEAD0003ULL;

    return XXH64_digest(&st);
}
