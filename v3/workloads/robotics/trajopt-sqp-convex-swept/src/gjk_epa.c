#include "gjk_epa.h"
#include <math.h>
#include <string.h>

typedef struct {
    double p[3];        /* Minkowski difference point a - b */
    double a[3];        /* Support point on swept link hull */
    double b[3];        /* Support point on obstacle */
    double alpha;       /* 0.0 if from a0 (t), 1.0 if from a1 (t+1) */
} SupportPt;

static inline double d3_dot(const double a[3], const double b[3]) {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

static inline void d3_sub(double out[3], const double a[3], const double b[3]) {
    out[0] = a[0] - b[0];
    out[1] = a[1] - b[1];
    out[2] = a[2] - b[2];
}

static inline void d3_cross(double out[3], const double a[3], const double b[3]) {
    out[0] = a[1] * b[2] - a[2] * b[1];
    out[1] = a[2] * b[0] - a[0] * b[2];
    out[2] = a[0] * b[1] - a[1] * b[0];
}

static inline double d3_norm2(const double a[3]) {
    return a[0] * a[0] + a[1] * a[1] + a[2] * a[2];
}

double swept_aabb_min_dist(const ConvexPolytope *a0, const ConvexPolytope *a1,
                           const ConvexPolytope *obs) {
    float minx = a0->aabb_min.x < a1->aabb_min.x ? a0->aabb_min.x : a1->aabb_min.x;
    float miny = a0->aabb_min.y < a1->aabb_min.y ? a0->aabb_min.y : a1->aabb_min.y;
    float minz = a0->aabb_min.z < a1->aabb_min.z ? a0->aabb_min.z : a1->aabb_min.z;
    float maxx = a0->aabb_max.x > a1->aabb_max.x ? a0->aabb_max.x : a1->aabb_max.x;
    float maxy = a0->aabb_max.y > a1->aabb_max.y ? a0->aabb_max.y : a1->aabb_max.y;
    float maxz = a0->aabb_max.z > a1->aabb_max.z ? a0->aabb_max.z : a1->aabb_max.z;

    float dx = 0.0f, dy = 0.0f, dz = 0.0f;
    if (maxx < obs->aabb_min.x) dx = obs->aabb_min.x - maxx;
    else if (obs->aabb_max.x < minx) dx = minx - obs->aabb_max.x;
    if (maxy < obs->aabb_min.y) dy = obs->aabb_min.y - maxy;
    else if (obs->aabb_max.y < miny) dy = miny - obs->aabb_max.y;
    if (maxz < obs->aabb_min.z) dz = obs->aabb_min.z - maxz;
    else if (obs->aabb_max.z < minz) dz = minz - obs->aabb_max.z;

    return sqrt((double)(dx * dx + dy * dy + dz * dz));
}

/* Vectorized polytope support point using Relaxed SIMD FMA */
static int32_t polytope_support_idx(const ConvexPolytope *poly, const Vec3f *dir, float *best_dot_out) {
    int32_t best_i = 0;
    float best_d = vec3_dot_relaxed(&poly->verts[0], dir);
    for (int32_t i = 1; i < poly->num_verts; i++) {
        float d = vec3_dot_relaxed(&poly->verts[i], dir);
        if (d > best_d) {
            best_d = d;
            best_i = i;
        }
    }
    *best_dot_out = best_d;
    return best_i;
}

/* Support of Minkowski difference conv(a0 U a1) - obs along direction dir */
static SupportPt swept_support(const ConvexPolytope *a0,
                               const ConvexPolytope *a1,
                               const ConvexPolytope *obs,
                               const double dir[3]) {
    Vec3f df = { (float)dir[0], (float)dir[1], (float)dir[2], 0.0f };
    Vec3f ndf = { -(float)dir[0], -(float)dir[1], -(float)dir[2], 0.0f };

    float d0 = 0.0f, d1 = 0.0f, db = 0.0f;
    int32_t i0 = polytope_support_idx(a0, &df, &d0);
    int32_t i1 = polytope_support_idx(a1, &df, &d1);
    int32_t ib = polytope_support_idx(obs, &ndf, &db);

    SupportPt sp;
    if (d0 >= d1) {
        sp.a[0] = a0->verts[i0].x;
        sp.a[1] = a0->verts[i0].y;
        sp.a[2] = a0->verts[i0].z;
        sp.alpha = 0.0;
    } else {
        sp.a[0] = a1->verts[i1].x;
        sp.a[1] = a1->verts[i1].y;
        sp.a[2] = a1->verts[i1].z;
        sp.alpha = 1.0;
    }
    sp.b[0] = obs->verts[ib].x;
    sp.b[1] = obs->verts[ib].y;
    sp.b[2] = obs->verts[ib].z;
    d3_sub(sp.p, sp.a, sp.b);
    return sp;
}

/* Closest point on segment AB to origin; returns barycentric (1-t, t) */
static void closest_on_segment(const double a[3], const double b[3],
                               double out[3], double *la, double *lb) {
    double ab[3];
    d3_sub(ab, b, a);
    double denom = d3_norm2(ab);
    double t = 0.0;
    if (denom > 1e-14) {
        t = -d3_dot(a, ab) / denom;
        if (t < 0.0) t = 0.0;
        if (t > 1.0) t = 1.0;
    }
    *la = 1.0 - t;
    *lb = t;
    for (int k = 0; k < 3; k++) out[k] = (*la) * a[k] + (*lb) * b[k];
}

/* Closest point on triangle ABC to origin; returns barycentric (la, lb, lc) */
static void closest_on_triangle(const double a[3], const double b[3], const double c[3],
                                double out[3], double *la, double *lb, double *lc) {
    double ab[3], ac[3];
    d3_sub(ab, b, a);
    d3_sub(ac, c, a);

    double d1 = -d3_dot(ab, a);
    double d2 = -d3_dot(ac, a);
    if (d1 <= 0.0 && d2 <= 0.0) {
        *la = 1.0; *lb = 0.0; *lc = 0.0;
        memcpy(out, a, sizeof(double) * 3);
        return;
    }

    double d3 = -d3_dot(ab, b);
    double d4 = -d3_dot(ac, b);
    if (d3 >= 0.0 && d4 <= d3) {
        *la = 0.0; *lb = 1.0; *lc = 0.0;
        memcpy(out, b, sizeof(double) * 3);
        return;
    }

    double vc = d1 * d4 - d3 * d2;
    if (vc <= 0.0 && d1 >= 0.0 && d3 <= 0.0) {
        double v = d1 / (d1 - d3 + 1e-18);
        *la = 1.0 - v; *lb = v; *lc = 0.0;
        for (int k = 0; k < 3; k++) out[k] = (*la) * a[k] + (*lb) * b[k];
        return;
    }

    double d5 = -d3_dot(ab, c);
    double d6 = -d3_dot(ac, c);
    if (d6 >= 0.0 && d5 <= d6) {
        *la = 0.0; *lb = 0.0; *lc = 1.0;
        memcpy(out, c, sizeof(double) * 3);
        return;
    }

    double vb = d5 * d2 - d1 * d6;
    if (vb <= 0.0 && d2 >= 0.0 && d6 <= 0.0) {
        double w = d2 / (d2 - d6 + 1e-18);
        *la = 1.0 - w; *lb = 0.0; *lc = w;
        for (int k = 0; k < 3; k++) out[k] = (*la) * a[k] + (*lc) * c[k];
        return;
    }

    double va = d3 * d6 - d5 * d4;
    if (va <= 0.0 && (d4 - d3) >= 0.0 && (d5 - d6) >= 0.0) {
        double w = (d4 - d3) / ((d4 - d3) + (d5 - d6) + 1e-18);
        *la = 0.0; *lb = 1.0 - w; *lc = w;
        for (int k = 0; k < 3; k++) out[k] = (*lb) * b[k] + (*lc) * c[k];
        return;
    }

    double denom = 1.0 / (va + vb + vc + 1e-18);
    double v = vb * denom;
    double w = vc * denom;
    *la = 1.0 - v - w;
    *lb = v;
    *lc = w;
    for (int k = 0; k < 3; k++) out[k] = (*la) * a[k] + (*lb) * b[k] + (*lc) * c[k];
}

static bool point_outside_plane(const double a[3], const double b[3],
                                const double c[3], const double d[3]) {
    double ab[3], ac[3], ad[3], n[3];
    d3_sub(ab, b, a);
    d3_sub(ac, c, a);
    d3_sub(ad, d, a);
    d3_cross(n, ab, ac);
    double sign_o = -d3_dot(a, n);
    double sign_d = d3_dot(ad, n);
    return (sign_o * sign_d) < 0.0;
}

/* Reduce simplex (1..4 points) to minimal subset closest to origin.
 * Returns true if origin lies strictly inside tetrahedron. */
static bool reduce_simplex(SupportPt simp[4], int32_t *n_io, double closest[3], double bary[4]) {
    int32_t n = *n_io;
    if (n == 1) {
        memcpy(closest, simp[0].p, sizeof(double) * 3);
        bary[0] = 1.0;
        return false;
    }
    if (n == 2) {
        double l0, l1;
        closest_on_segment(simp[0].p, simp[1].p, closest, &l0, &l1);
        if (l0 <= 1e-12) {
            simp[0] = simp[1]; *n_io = 1; bary[0] = 1.0;
        } else if (l1 <= 1e-12) {
            *n_io = 1; bary[0] = 1.0;
        } else {
            bary[0] = l0; bary[1] = l1;
        }
        return false;
    }
    if (n == 3) {
        double l0, l1, l2;
        closest_on_triangle(simp[0].p, simp[1].p, simp[2].p, closest, &l0, &l1, &l2);
        SupportPt kept[3];
        double kb[3];
        int32_t kn = 0;
        double ls[3] = { l0, l1, l2 };
        for (int i = 0; i < 3; i++) {
            if (ls[i] > 1e-12) { kept[kn] = simp[i]; kb[kn] = ls[i]; kn++; }
        }
        if (kn == 0) { kept[0] = simp[0]; kb[0] = 1.0; kn = 1; }
        for (int i = 0; i < kn; i++) { simp[i] = kept[i]; bary[i] = kb[i]; }
        *n_io = kn;
        return false;
    }

    /* n == 4: Tetrahedron — test all 4 faces */
    static const int faces[4][4] = {
        { 0, 1, 2, 3 },
        { 0, 2, 3, 1 },
        { 0, 3, 1, 2 },
        { 1, 3, 2, 0 }
    };
    bool inside = true;
    double best_d2 = 1e30;
    double best_q[3] = { 0, 0, 0 };
    SupportPt best_s[3];
    double best_b[3] = { 1, 0, 0 };
    int32_t best_kn = 0;

    for (int f = 0; f < 4; f++) {
        int i0 = faces[f][0], i1 = faces[f][1], i2 = faces[f][2], opp = faces[f][3];
        if (point_outside_plane(simp[i0].p, simp[i1].p, simp[i2].p, simp[opp].p)) {
            inside = false;
            double q[3], l0, l1, l2;
            closest_on_triangle(simp[i0].p, simp[i1].p, simp[i2].p, q, &l0, &l1, &l2);
            double d2 = d3_norm2(q);
            if (d2 < best_d2) {
                best_d2 = d2;
                memcpy(best_q, q, sizeof(q));
                int idxs[3] = { i0, i1, i2 };
                double ls[3] = { l0, l1, l2 };
                best_kn = 0;
                for (int k = 0; k < 3; k++) {
                    if (ls[k] > 1e-12) {
                        best_s[best_kn] = simp[idxs[k]];
                        best_b[best_kn] = ls[k];
                        best_kn++;
                    }
                }
            }
        }
    }

    if (inside) {
        closest[0] = closest[1] = closest[2] = 0.0;
        bary[0] = bary[1] = bary[2] = bary[3] = 0.25;
        return true;
    }

    if (best_kn == 0) {
        best_s[0] = simp[0]; best_b[0] = 1.0; best_kn = 1;
        memcpy(best_q, simp[0].p, sizeof(double) * 3);
    }
    for (int i = 0; i < best_kn; i++) { simp[i] = best_s[i]; bary[i] = best_b[i]; }
    *n_io = best_kn;
    memcpy(closest, best_q, sizeof(double) * 3);
    return false;
}

/* -------------------------------------------------------------------------
 * EPA (Expanding Polytope Algorithm) for exact penetration depth & normal
 * ------------------------------------------------------------------------- */
#define EPA_MAX_VERTS 40
#define EPA_MAX_FACES 64

typedef struct {
    int32_t v[3];
    double normal[3];
    double dist;
    bool valid;
} EpaFace;

static bool epa_make_face(const SupportPt *verts, int32_t i0, int32_t i1, int32_t i2, EpaFace *f) {
    double ab[3], ac[3], n[3];
    d3_sub(ab, verts[i1].p, verts[i0].p);
    d3_sub(ac, verts[i2].p, verts[i0].p);
    d3_cross(n, ab, ac);
    double len = sqrt(d3_norm2(n));
    if (len < 1e-12) {
        f->valid = false;
        return false;
    }
    n[0] /= len; n[1] /= len; n[2] /= len;
    double dist = d3_dot(n, verts[i0].p);
    if (dist < 0.0) {
        /* Flip orientation so normal points away from origin */
        n[0] = -n[0]; n[1] = -n[1]; n[2] = -n[2];
        dist = -dist;
        int32_t tmp = i1; i1 = i2; i2 = tmp;
    }
    f->v[0] = i0; f->v[1] = i1; f->v[2] = i2;
    f->normal[0] = n[0]; f->normal[1] = n[1]; f->normal[2] = n[2];
    f->dist = dist;
    f->valid = true;
    return true;
}

static void run_epa(const ConvexPolytope *a0, const ConvexPolytope *a1,
                    const ConvexPolytope *obs,
                    const SupportPt init_simp[4], int32_t init_n,
                    GjkSweptResult *out) {
    SupportPt verts[EPA_MAX_VERTS];
    int32_t nv = init_n;
    for (int32_t i = 0; i < init_n; i++) verts[i] = init_simp[i];

    /* Ensure we have a 4-vertex tetrahedron before starting EPA */
    static const double dirs[6][3] = {
        {1,0,0}, {-1,0,0}, {0,1,0}, {0,-1,0}, {0,0,1}, {0,0,-1}
    };
    for (int d = 0; d < 6 && nv < 4; d++) {
        SupportPt cand = swept_support(a0, a1, obs, dirs[d]);
        bool dup = false;
        for (int k = 0; k < nv; k++) {
            double diff[3];
            d3_sub(diff, cand.p, verts[k].p);
            if (d3_norm2(diff) < 1e-9) { dup = true; break; }
        }
        if (!dup) verts[nv++] = cand;
    }
    if (nv < 4) {
        out->signed_dist = -0.005;
        out->normal[0] = 0.0; out->normal[1] = 0.0; out->normal[2] = 1.0;
        memcpy(out->p_link, verts[0].a, sizeof(double) * 3);
        memcpy(out->p_obs, verts[0].b, sizeof(double) * 3);
        out->alpha = verts[0].alpha;
        out->penetrating = true;
        return;
    }

    EpaFace faces[EPA_MAX_FACES];
    int32_t nf = 0;
    epa_make_face(verts, 0, 1, 2, &faces[nf++]);
    epa_make_face(verts, 0, 2, 3, &faces[nf++]);
    epa_make_face(verts, 0, 3, 1, &faces[nf++]);
    epa_make_face(verts, 1, 3, 2, &faces[nf++]);

    int32_t best_f = 0;
    for (int iter = 0; iter < 18 && nv < EPA_MAX_VERTS; iter++) {
        best_f = -1;
        double min_dist = 1e30;
        for (int32_t f = 0; f < nf; f++) {
            if (faces[f].valid && faces[f].dist < min_dist) {
                min_dist = faces[f].dist;
                best_f = f;
            }
        }
        if (best_f < 0) break;

        SupportPt sup = swept_support(a0, a1, obs, faces[best_f].normal);
        double d_sup = d3_dot(sup.p, faces[best_f].normal);
        if (d_sup - min_dist < 1e-4) break;

        int32_t new_v = nv++;
        verts[new_v] = sup;

        /* Collect horizon boundary edges of faces visible from sup */
        int32_t edge_u[EPA_MAX_FACES * 3];
        int32_t edge_v[EPA_MAX_FACES * 3];
        int32_t num_edges = 0;

        for (int32_t f = 0; f < nf; f++) {
            if (!faces[f].valid) continue;
            double diff[3];
            d3_sub(diff, sup.p, verts[faces[f].v[0]].p);
            if (d3_dot(faces[f].normal, diff) > 1e-9) {
                faces[f].valid = false;
                for (int e = 0; e < 3; e++) {
                    int32_t u = faces[f].v[e];
                    int32_t v = faces[f].v[(e + 1) % 3];
                    /* Cancel opposite edge if already present */
                    bool found_rev = false;
                    for (int32_t k = 0; k < num_edges; k++) {
                        if (edge_u[k] == v && edge_v[k] == u) {
                            edge_u[k] = edge_u[num_edges - 1];
                            edge_v[k] = edge_v[num_edges - 1];
                            num_edges--;
                            found_rev = true;
                            break;
                        }
                    }
                    if (!found_rev && num_edges < EPA_MAX_FACES * 3) {
                        edge_u[num_edges] = u;
                        edge_v[num_edges] = v;
                        num_edges++;
                    }
                }
            }
        }

        for (int32_t e = 0; e < num_edges && nf < EPA_MAX_FACES; e++) {
            epa_make_face(verts, edge_u[e], edge_v[e], new_v, &faces[nf++]);
        }
    }

    if (best_f < 0 || !faces[best_f].valid) {
        best_f = 0;
        double min_d = 1e30;
        for (int32_t f = 0; f < nf; f++) {
            if (faces[f].valid && faces[f].dist < min_d) {
                min_d = faces[f].dist;
                best_f = f;
            }
        }
    }

    const EpaFace *bf = &faces[best_f];
    double proj[3], l0, l1, l2;
    closest_on_triangle(verts[bf->v[0]].p, verts[bf->v[1]].p, verts[bf->v[2]].p,
                        proj, &l0, &l1, &l2);

    out->signed_dist = -bf->dist;
    /* Normal points from obstacle toward link (direction to move link to separate) */
    out->normal[0] = -bf->normal[0];
    out->normal[1] = -bf->normal[1];
    out->normal[2] = -bf->normal[2];
    for (int k = 0; k < 3; k++) {
        out->p_link[k] = l0 * verts[bf->v[0]].a[k]
                       + l1 * verts[bf->v[1]].a[k]
                       + l2 * verts[bf->v[2]].a[k];
        out->p_obs[k]  = l0 * verts[bf->v[0]].b[k]
                       + l1 * verts[bf->v[1]].b[k]
                       + l2 * verts[bf->v[2]].b[k];
    }
    out->alpha = l0 * verts[bf->v[0]].alpha
               + l1 * verts[bf->v[1]].alpha
               + l2 * verts[bf->v[2]].alpha;
    out->penetrating = true;
}

void gjk_epa_swept_distance(const ConvexPolytope *a0,
                            const ConvexPolytope *a1,
                            const ConvexPolytope *obs,
                            GjkSweptResult *out,
                            int32_t *gjk_counter,
                            int32_t *epa_counter) {
    if (gjk_counter) (*gjk_counter)++;

    /* Initial search direction between centroids */
    double dir[3] = {
        0.5 * (a0->aabb_min.x + a0->aabb_max.x) - 0.5 * (obs->aabb_min.x + obs->aabb_max.x),
        0.5 * (a0->aabb_min.y + a0->aabb_max.y) - 0.5 * (obs->aabb_min.y + obs->aabb_max.y),
        0.5 * (a0->aabb_min.z + a0->aabb_max.z) - 0.5 * (obs->aabb_min.z + obs->aabb_max.z)
    };
    if (d3_norm2(dir) < 1e-10) { dir[0] = 1.0; dir[1] = 0.0; dir[2] = 0.0; }

    SupportPt simp[4];
    int32_t n = 1;
    simp[0] = swept_support(a0, a1, obs, dir);

    double closest[3];
    memcpy(closest, simp[0].p, sizeof(closest));
    double bary[4] = { 1.0, 0.0, 0.0, 0.0 };

    for (int iter = 0; iter < 28; iter++) {
        double d2 = d3_norm2(closest);
        if (d2 < 1e-10) {
            if (epa_counter) (*epa_counter)++;
            run_epa(a0, a1, obs, simp, n, out);
            return;
        }

        double sdir[3] = { -closest[0], -closest[1], -closest[2] };
        SupportPt w = swept_support(a0, a1, obs, sdir);

        /* Termination check: no strictly closer support point along -closest */
        double gap = d3_dot(closest, closest) - d3_dot(closest, w.p);
        if (gap <= 1e-6 * d2 + 1e-9) {
            break;
        }

        /* Duplicate check */
        bool dup = false;
        for (int32_t k = 0; k < n; k++) {
            double diff[3];
            d3_sub(diff, w.p, simp[k].p);
            if (d3_norm2(diff) < 1e-11) { dup = true; break; }
        }
        if (dup) break;

        simp[n++] = w;
        if (reduce_simplex(simp, &n, closest, bary)) {
            if (epa_counter) (*epa_counter)++;
            run_epa(a0, a1, obs, simp, n, out);
            return;
        }
    }

    double dist = sqrt(d3_norm2(closest));
    if (dist < 1e-6) {
        if (epa_counter) (*epa_counter)++;
        run_epa(a0, a1, obs, simp, n, out);
        return;
    }

    out->signed_dist = dist;
    out->normal[0] = closest[0] / dist;
    out->normal[1] = closest[1] / dist;
    out->normal[2] = closest[2] / dist;
    out->p_link[0] = out->p_link[1] = out->p_link[2] = 0.0;
    out->p_obs[0]  = out->p_obs[1]  = out->p_obs[2]  = 0.0;
    out->alpha = 0.0;
    for (int32_t i = 0; i < n; i++) {
        for (int k = 0; k < 3; k++) {
            out->p_link[k] += bary[i] * simp[i].a[k];
            out->p_obs[k]  += bary[i] * simp[i].b[k];
        }
        out->alpha += bary[i] * simp[i].alpha;
    }
    out->penetrating = false;
}
