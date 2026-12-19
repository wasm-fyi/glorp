#include "minkowski.h"
#include <math.h>
#include <wasm_simd128.h>

static inline double cross2(Vec2 a, Vec2 b) {
    return a.x * b.y - a.y * b.x;
}

static inline Vec2 outward_normal(Vec2 a, Vec2 b) {
    /* For CCW outer boundary (or CW hole boundary, where inside is still to the left of directed edge):
       outward right-hand normal of directed edge (dx, dy) is (dy, -dx) */
    return (Vec2){b.y - a.y, -(b.x - a.x)};
}

/* Returns true if test normal `n` lies in the closed CCW arc from `n_prev` to `n_next`
   (or CW arc when vertex is reflex, handled uniformly via strict sign test) */
static inline bool normal_in_cone(Vec2 n_prev, Vec2 n_next, Vec2 n) {
    double turn = cross2(n_prev, n_next);
    if (turn > 1e-12) {
        /* Convex vertex: normal sweeps CCW from n_prev to n_next */
        return cross2(n_prev, n) >= -1e-9 && cross2(n, n_next) >= -1e-9;
    } else if (turn < -1e-12) {
        /* Reflex vertex: normal sweeps CW from n_prev to n_next */
        return cross2(n_next, n) >= -1e-9 && cross2(n, n_prev) >= -1e-9;
    } else {
        /* Collinear vertex */
        double dot = n_prev.x * n.x + n_prev.y * n.y;
        return dot > 0.0 && fabs(cross2(n_prev, n)) <= 1e-9;
    }
}

size_t extract_convolution_cycles(const Polygon2D *p, const Polygon2D *q,
                                  ConvSeg *out_segs, size_t max_segs,
                                  uint32_t *out_exn_guards) {
    size_t count = 0;
    uint32_t guards = 0;

    for (size_t rp = 0; rp < p->num_rings; ++rp) {
        const PolyRing *RP = &p->rings[rp];
        const size_t np = RP->count;
        for (size_t rq = 0; rq < q->num_rings; ++rq) {
            const PolyRing *RQ = &q->rings[rq];
            const size_t nq = RQ->count;

            /* 1. Translate each edge of P by vertices of Q whose normal cone contains P-edge normal */
            for (size_t i = 0; i < np; ++i) {
                Vec2 p0 = RP->pts[i];
                Vec2 p1 = RP->pts[(i + 1) % np];
                Vec2 n_e = outward_normal(p0, p1);
                double len2 = n_e.x * n_e.x + n_e.y * n_e.y;
                if (minkowski_guard_segment_exn(len2, 1.0, (int32_t)i) != 0) {
                    ++guards;
                    continue;
                }

                for (size_t j = 0; j < nq; ++j) {
                    Vec2 q_prev = RQ->pts[(j + nq - 1) % nq];
                    Vec2 q_cur  = RQ->pts[j];
                    Vec2 q_next = RQ->pts[(j + 1) % nq];
                    Vec2 nq_prev = outward_normal(q_prev, q_cur);
                    Vec2 nq_next = outward_normal(q_cur, q_next);

                    /* Guard collinear normal pair via Wasm 3.0 exception */
                    double turn = cross2(nq_prev, nq_next);
                    if (minkowski_guard_segment_exn(1.0, turn, (int32_t)(i * 100 + j)) != 0) {
                        ++guards;
                    }

                    if (normal_in_cone(nq_prev, nq_next, n_e) && count < max_segs) {
                        v128_t vp0 = wasm_v128_load(&p0.x);
                        v128_t vp1 = wasm_v128_load(&p1.x);
                        v128_t vq  = wasm_v128_load(&q_cur.x);
                        v128_t s_a = wasm_f64x2_relaxed_madd(vq, wasm_f64x2_splat(1.0), vp0);
                        v128_t s_b = wasm_f64x2_relaxed_madd(vq, wasm_f64x2_splat(1.0), vp1);
                        wasm_v128_store(&out_segs[count].a.x, s_a);
                        wasm_v128_store(&out_segs[count].b.x, s_b);
                        ++count;
                    }
                }
            }

            /* 2. Symmetrically translate each edge of Q by vertices of P */
            for (size_t j = 0; j < nq; ++j) {
                Vec2 q0 = RQ->pts[j];
                Vec2 q1 = RQ->pts[(j + 1) % nq];
                Vec2 n_f = outward_normal(q0, q1);
                double len2 = n_f.x * n_f.x + n_f.y * n_f.y;
                if (minkowski_guard_segment_exn(len2, 1.0, (int32_t)j) != 0) {
                    ++guards;
                    continue;
                }

                for (size_t i = 0; i < np; ++i) {
                    Vec2 p_prev = RP->pts[(i + np - 1) % np];
                    Vec2 p_cur  = RP->pts[i];
                    Vec2 p_next = RP->pts[(i + 1) % np];
                    Vec2 np_prev = outward_normal(p_prev, p_cur);
                    Vec2 np_next = outward_normal(p_cur, p_next);

                    if (normal_in_cone(np_prev, np_next, n_f) && count < max_segs) {
                        v128_t vq0 = wasm_v128_load(&q0.x);
                        v128_t vq1 = wasm_v128_load(&q1.x);
                        v128_t vp  = wasm_v128_load(&p_cur.x);
                        v128_t s_a = wasm_f64x2_relaxed_madd(vp, wasm_f64x2_splat(1.0), vq0);
                        v128_t s_b = wasm_f64x2_relaxed_madd(vp, wasm_f64x2_splat(1.0), vq1);
                        wasm_v128_store(&out_segs[count].a.x, s_a);
                        wasm_v128_store(&out_segs[count].b.x, s_b);
                        ++count;
                    }
                }
            }
        }
    }

    *out_exn_guards = guards;
    return count;
}
