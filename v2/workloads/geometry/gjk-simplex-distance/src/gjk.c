#include "gjk.h"
#include <math.h>

static void simplex_keep_1(GjkSimplex *s, int32_t i0) {
    s->p[0] = s->p[i0];
    s->a[0] = s->a[i0];
    s->b[0] = s->b[i0];
    s->ia[0] = s->ia[i0];
    s->ib[0] = s->ib[i0];
    s->lambda[0] = 1.0f;
    s->n = 1;
}

static void simplex_keep_2(GjkSimplex *s, int32_t i0, int32_t i1, float l0, float l1) {
    v128_t p0 = s->p[i0], p1 = s->p[i1];
    v128_t a0 = s->a[i0], a1 = s->a[i1];
    v128_t b0 = s->b[i0], b1 = s->b[i1];
    int32_t ia0 = s->ia[i0], ia1 = s->ia[i1];
    int32_t ib0 = s->ib[i0], ib1 = s->ib[i1];
    s->p[0] = p0; s->p[1] = p1;
    s->a[0] = a0; s->a[1] = a1;
    s->b[0] = b0; s->b[1] = b1;
    s->ia[0] = ia0; s->ia[1] = ia1;
    s->ib[0] = ib0; s->ib[1] = ib1;
    s->lambda[0] = l0; s->lambda[1] = l1;
    s->n = 2;
}

static void simplex_keep_3(
    GjkSimplex *s,
    int32_t i0, int32_t i1, int32_t i2,
    float l0, float l1, float l2
) {
    v128_t p0 = s->p[i0], p1 = s->p[i1], p2 = s->p[i2];
    v128_t a0 = s->a[i0], a1 = s->a[i1], a2 = s->a[i2];
    v128_t b0 = s->b[i0], b1 = s->b[i1], b2 = s->b[i2];
    int32_t ia0 = s->ia[i0], ia1 = s->ia[i1], ia2 = s->ia[i2];
    int32_t ib0 = s->ib[i0], ib1 = s->ib[i1], ib2 = s->ib[i2];
    s->p[0] = p0; s->p[1] = p1; s->p[2] = p2;
    s->a[0] = a0; s->a[1] = a1; s->a[2] = a2;
    s->b[0] = b0; s->b[1] = b1; s->b[2] = b2;
    s->ia[0] = ia0; s->ia[1] = ia1; s->ia[2] = ia2;
    s->ib[0] = ib0; s->ib[1] = ib1; s->ib[2] = ib2;
    s->lambda[0] = l0; s->lambda[1] = l1; s->lambda[2] = l2;
    s->n = 3;
}

static v128_t solve_segment_2(GjkSimplex *s, int32_t i0, int32_t i1, int32_t reduce) {
    v128_t A = s->p[i0];
    v128_t B = s->p[i1];
    v128_t AB = v3_sub(B, A);
    float d2 = v3_norm2(AB);
    if (d2 <= 1e-12f) {
        if (reduce) simplex_keep_1(s, i0);
        return A;
    }
    float t = -v3_dot(A, AB) / d2;
    if (t <= 0.0f) {
        if (reduce) simplex_keep_1(s, i0);
        return A;
    }
    if (t >= 1.0f) {
        if (reduce) simplex_keep_1(s, i1);
        return B;
    }
    if (reduce) simplex_keep_2(s, i0, i1, 1.0f - t, t);
    return v3_add(A, v3_scale(AB, t));
}

/* Exact Voronoi-region closest point on triangle (p[i0], p[i1], p[i2]) to origin */
static v128_t solve_triangle_3(
    GjkSimplex *s,
    int32_t i0, int32_t i1, int32_t i2,
    int32_t *out_mask, float *out_l
) {
    v128_t A = s->p[i0];
    v128_t B = s->p[i1];
    v128_t C = s->p[i2];

    v128_t AB = v3_sub(B, A);
    v128_t AC = v3_sub(C, A);
    v128_t AO = v3_neg(A);

    float d1 = v3_dot(AB, AO);
    float d2 = v3_dot(AC, AO);
    if (d1 <= 0.0f && d2 <= 0.0f) {
        *out_mask = 1;
        out_l[0] = 1.0f; out_l[1] = 0.0f; out_l[2] = 0.0f;
        return A;
    }

    v128_t BO = v3_neg(B);
    float d3 = v3_dot(AB, BO);
    float d4 = v3_dot(AC, BO);
    if (d3 >= 0.0f && d4 <= d3) {
        *out_mask = 2;
        out_l[0] = 0.0f; out_l[1] = 1.0f; out_l[2] = 0.0f;
        return B;
    }

    float vc = d1 * d4 - d3 * d2;
    if (vc <= 0.0f && d1 >= 0.0f && d3 <= 0.0f) {
        float v = d1 / (d1 - d3);
        *out_mask = 3;
        out_l[0] = 1.0f - v; out_l[1] = v; out_l[2] = 0.0f;
        return v3_add(A, v3_scale(AB, v));
    }

    v128_t CO = v3_neg(C);
    float d5 = v3_dot(AB, CO);
    float d6 = v3_dot(AC, CO);
    if (d6 >= 0.0f && d5 <= d6) {
        *out_mask = 4;
        out_l[0] = 0.0f; out_l[1] = 0.0f; out_l[2] = 1.0f;
        return C;
    }

    float vb = d5 * d2 - d1 * d6;
    if (vb <= 0.0f && d2 >= 0.0f && d6 <= 0.0f) {
        float w = d2 / (d2 - d6);
        *out_mask = 5;
        out_l[0] = 1.0f - w; out_l[1] = 0.0f; out_l[2] = w;
        return v3_add(A, v3_scale(AC, w));
    }

    float va = d3 * d6 - d5 * d4;
    if (va <= 0.0f && (d4 - d3) >= 0.0f && (d5 - d6) >= 0.0f) {
        float w = (d4 - d3) / ((d4 - d3) + (d5 - d6));
        *out_mask = 6;
        out_l[0] = 0.0f; out_l[1] = 1.0f - w; out_l[2] = w;
        return v3_add(B, v3_scale(v3_sub(C, B), w));
    }

    float denom = 1.0f / (va + vb + vc);
    float v = vb * denom;
    float w = vc * denom;
    float u = 1.0f - v - w;
    *out_mask = 7;
    out_l[0] = u; out_l[1] = v; out_l[2] = w;
    return v3_add(A, v3_add(v3_scale(AB, v), v3_scale(AC, w)));
}

static void apply_tri_reduction(GjkSimplex *s, int32_t i0, int32_t i1, int32_t i2, int32_t mask, const float *l) {
    if (mask == 1) simplex_keep_1(s, i0);
    else if (mask == 2) simplex_keep_1(s, i1);
    else if (mask == 4) simplex_keep_1(s, i2);
    else if (mask == 3) simplex_keep_2(s, i0, i1, l[0], l[1]);
    else if (mask == 5) simplex_keep_2(s, i0, i2, l[0], l[2]);
    else if (mask == 6) simplex_keep_2(s, i1, i2, l[1], l[2]);
    else simplex_keep_3(s, i0, i1, i2, l[0], l[1], l[2]);
}

/* Returns 1 if origin is inside tetrahedron, 0 otherwise with reduced simplex and closest v */
static int32_t reduce_simplex(GjkSimplex *s, v128_t *out_v) {
    if (s->n == 1) {
        s->lambda[0] = 1.0f;
        *out_v = s->p[0];
        return 0;
    }
    if (s->n == 2) {
        *out_v = solve_segment_2(s, 0, 1, 1);
        return 0;
    }
    if (s->n == 3) {
        int32_t mask = 0;
        float l[3] = {0.0f, 0.0f, 0.0f};
        *out_v = solve_triangle_3(s, 0, 1, 2, &mask, l);
        apply_tri_reduction(s, 0, 1, 2, mask, l);
        return 0;
    }

    /* 4-simplex (tetrahedron): test if origin is behind all 4 outward faces */
    static const int32_t faces[4][4] = {
        {0, 1, 2, 3},
        {0, 2, 3, 1},
        {0, 3, 1, 2},
        {1, 3, 2, 0},
    };
    int32_t outside_any = 0;
    float best_norm2 = 1e30f;
    v128_t best_v = s->p[0];
    int32_t best_f = 0;
    int32_t best_mask = 0;
    float best_l[3] = {0.0f, 0.0f, 0.0f};

    for (int32_t f = 0; f < 4; f++) {
        int32_t i0 = faces[f][0], i1 = faces[f][1], i2 = faces[f][2], opp = faces[f][3];
        v128_t A = s->p[i0];
        v128_t B = s->p[i1];
        v128_t C = s->p[i2];
        v128_t D = s->p[opp];
        v128_t n = v3_cross(v3_sub(B, A), v3_sub(C, A));
        /* Orient normal outward away from opposite vertex D */
        if (v3_dot(n, v3_sub(D, A)) > 0.0f) {
            n = v3_neg(n);
        }
        /* If origin is on the outward side of this face (dot(n, -A) > 0) */
        if (v3_dot(n, v3_neg(A)) > 1e-7f) {
            outside_any = 1;
            int32_t mask = 0;
            float l[3] = {0.0f, 0.0f, 0.0f};
            v128_t cand = solve_triangle_3(s, i0, i1, i2, &mask, l);
            float n2 = v3_norm2(cand);
            if (n2 < best_norm2) {
                best_norm2 = n2;
                best_v = cand;
                best_f = f;
                best_mask = mask;
                best_l[0] = l[0]; best_l[1] = l[1]; best_l[2] = l[2];
            }
        }
    }

    if (!outside_any) {
        /* Origin lies inside tetrahedron */
        s->lambda[0] = 0.25f;
        s->lambda[1] = 0.25f;
        s->lambda[2] = 0.25f;
        s->lambda[3] = 0.25f;
        *out_v = v3_make(0.0f, 0.0f, 0.0f);
        return 1;
    }

    apply_tri_reduction(
        s,
        faces[best_f][0],
        faces[best_f][1],
        faces[best_f][2],
        best_mask,
        best_l
    );
    *out_v = best_v;
    return 0;
}

GjkResult gjk_distance(ConvexHull *a, ConvexHull *b) {
    GjkSimplex s;
    s.n = 0;

    v128_t init_dir = v3_sub(a->pos, b->pos);
    if (v3_norm2(init_dir) < 1e-10f) {
        init_dir = v3_make(1.0f, 0.0f, 0.0f);
    }

    int32_t ia = 0, ib = 0;
    v128_t sa = hull_support_cached(a, v3_neg(init_dir), &ia);
    v128_t sb = hull_support_cached(b, init_dir, &ib);
    v128_t v = v3_sub(sa, sb);

    s.p[0] = v;
    s.a[0] = sa;
    s.b[0] = sb;
    s.ia[0] = ia;
    s.ib[0] = ib;
    s.lambda[0] = 1.0f;
    s.n = 1;

    GjkResult res;
    res.iterations = 0;
    res.colliding = 0;

    for (int32_t iter = 0; iter < 64; iter++) {
        res.iterations = iter + 1;
        float vv = v3_norm2(v);
        if (vv <= 1e-11f) {
            res.colliding = 1;
            break;
        }

        int32_t nia = 0, nib = 0;
        v128_t nsa = hull_support_cached(a, v3_neg(v), &nia);
        v128_t nsb = hull_support_cached(b, v, &nib);
        v128_t w = v3_sub(nsa, nsb);

        /* Lower-bound convergence test: ||v||^2 - dot(v, w) <= eps^2 * ||v||^2 */
        float vw = v3_dot(v, w);
        if (vv - vw <= 1e-6f * vv + 1e-10f) {
            break;
        }

        /* Duplicate vertex check prevents cycling on degenerate flat faces */
        int32_t dup = 0;
        for (int32_t k = 0; k < s.n; k++) {
            if (s.ia[k] == nia && s.ib[k] == nib) {
                dup = 1;
                break;
            }
        }
        if (dup) {
            break;
        }

        int32_t idx = s.n;
        s.p[idx] = w;
        s.a[idx] = nsa;
        s.b[idx] = nsb;
        s.ia[idx] = nia;
        s.ib[idx] = nib;
        s.n = idx + 1;

        if (reduce_simplex(&s, &v)) {
            res.colliding = 1;
            break;
        }
    }

    v128_t wa = v3_make(0.0f, 0.0f, 0.0f);
    v128_t wb = v3_make(0.0f, 0.0f, 0.0f);
    for (int32_t k = 0; k < s.n; k++) {
        wa = v3_add(wa, v3_scale(s.a[k], s.lambda[k]));
        wb = v3_add(wb, v3_scale(s.b[k], s.lambda[k]));
    }
    res.witness_a = wa;
    res.witness_b = wb;
    res.distance = res.colliding ? 0.0f : sqrtf(v3_norm2(v3_sub(wa, wb)));
    return res;
}
