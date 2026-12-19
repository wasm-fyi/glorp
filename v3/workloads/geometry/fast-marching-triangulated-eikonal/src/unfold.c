#include "fmm.h"

static inline double dmax0(double x) {
    return x > 0.0 ? x : 0.0;
}

static inline double v2_cross(Vec2 a, Vec2 b) {
    return a.x * b.y - a.y * b.x;
}

static inline double v2_dot(Vec2 a, Vec2 b) {
    return a.x * b.x + a.y * b.y;
}

static inline double v2_norm(Vec2 a) {
    return sqrt(a.x * a.x + a.y * a.y);
}

/* Compute 2D unfolded position of vertex D across edge (P1 -> P2) given distances
 * |P1 - D| = d1 and |P2 - D| = d2, placing D on the opposite half-plane from reference `ref`. */
static Vec2 place_opposite_vertex(Vec2 p1, Vec2 p2, double d1, double d2, Vec2 ref, int32_t *ok) {
    double ex = p2.x - p1.x;
    double ey = p2.y - p1.y;
    double L = sqrt(ex * ex + ey * ey);
    if (L < 1.0e-11) {
        *ok = 0;
        return (Vec2){ 0.0, 0.0 };
    }
    double ux = ex / L;
    double uy = ey / L;
    /* Normal perpendicular to (p2 - p1): (-uy, ux) */
    double nx = -uy;
    double ny = ux;
    /* Ensure normal points AWAY from ref */
    if ((ref.x - p1.x) * nx + (ref.y - p1.y) * ny > 0.0) {
        nx = -nx;
        ny = -ny;
    }

    double x = (d1 * d1 - d2 * d2 + L * L) / (2.0 * L);
    double h2 = d1 * d1 - x * x;
    if (h2 < 1.0e-14) h2 = 0.0;
    double h = sqrt(h2);

    *ok = 1;
    return (Vec2){ p1.x + x * ux + h * nx, p1.y + x * uy + h * ny };
}

static AcuteStencil make_stencil(int32_t va, int32_t vb, Vec2 pa, Vec2 pb) {
    double lb = v2_norm(pa);
    double la = v2_norm(pb);
    if (la < 1.0e-10 || lb < 1.0e-10) {
        return (AcuteStencil){ va, vb, 0.0f, 0.0f, 0.0f, 0.0f, 0 };
    }
    double cos_t = v2_dot(pa, pb) / (la * lb);
    if (cos_t > 1.0) cos_t = 1.0;
    if (cos_t < -1.0) cos_t = -1.0;
    double sin_t = sqrt(dmax0(1.0 - cos_t * cos_t));
    if (sin_t < 1.0e-7) {
        return (AcuteStencil){ va, vb, 0.0f, 0.0f, 0.0f, 0.0f, 0 };
    }
    return (AcuteStencil){
        va, vb, (float)la, (float)lb, (float)cos_t, (float)sin_t, 1
    };
}

/* Kimmel-Sethian (1998) obtuse-angle unfolding in 2D local tangent chart with C = (0, 0).
 * Returns 1 acute stencil directly if angle at C <= 90 deg, or unfolds across opposite
 * edge up to 6 hops to split the obtuse cone into acute virtual triangles. */
UnfoldResult unfold_obtuse_corner(const TriMesh *m, int32_t tri_id, int32_t corner_slot) {
    UnfoldResult res;
    res.count = 0;
    res.unfolded_hops = 0;

    const Tri *t0 = &m->tris[tri_id];
    int32_t vc = t0->v[corner_slot];
    int32_t va = t0->v[(corner_slot + 1) % 3];
    int32_t vb = t0->v[(corner_slot + 2) % 3];

    double lb = (double)vec3_dist(m->pos[vc], m->pos[va]);
    double la = (double)vec3_dist(m->pos[vc], m->pos[vb]);
    double lc = (double)vec3_dist(m->pos[va], m->pos[vb]);
    if (la < 1.0e-10 || lb < 1.0e-10 || lc < 1.0e-10) return res;

    double cos_t = (la * la + lb * lb - lc * lc) / (2.0 * la * lb);
    if (cos_t > 1.0) cos_t = 1.0;
    if (cos_t < -1.0) cos_t = -1.0;

    if (cos_t >= -1.0e-6) {
        double sin_t = sqrt(dmax0(1.0 - cos_t * cos_t));
        if (sin_t > 1.0e-7) {
            res.st[0] = (AcuteStencil){
                va, vb, (float)la, (float)lb, (float)cos_t, (float)sin_t, 1
            };
            res.count = 1;
        }
        return res;
    }

    /* Obtuse angle at C: place C = (0,0), A = (lb, 0), B = (la*cos_t, la*sin_t) */
    double sin_t = sqrt(dmax0(1.0 - cos_t * cos_t));
    Vec2 pc = { 0.0, 0.0 };
    Vec2 pa = { lb, 0.0 };
    Vec2 pb = { la * cos_t, la * sin_t };

    /* Opposite edge of corner_slot in tri_id is edge_slot = (corner_slot + 1) % 3 */
    int32_t cur_tri = tri_id;
    int32_t prev_tri = -1;
    int32_t cur_a = va;
    int32_t cur_b = vb;
    Vec2 cur_pa = pa;
    Vec2 cur_pb = pb;
    Vec2 cur_ref = pc;

    for (int32_t hop = 0; hop < 6; hop++) {
        const Tri *ct = &m->tris[cur_tri];
        int32_t edge_slot = -1;
        for (int32_t k = 0; k < 3; k++) {
            int32_t u = ct->v[k];
            int32_t v = ct->v[(k + 1) % 3];
            if ((u == cur_a && v == cur_b) || (u == cur_b && v == cur_a)) {
                edge_slot = k;
                break;
            }
        }
        if (edge_slot < 0) break;
        int32_t next_tri = ct->nbr[edge_slot];
        if (next_tri < 0 || next_tri == prev_tri) break;

        const Tri *nt = &m->tris[next_tri];
        int32_t vd = -1;
        for (int32_t k = 0; k < 3; k++) {
            if (nt->v[k] != cur_a && nt->v[k] != cur_b) {
                vd = nt->v[k];
                break;
            }
        }
        if (vd < 0) break;

        double da = (double)vec3_dist(m->pos[cur_a], m->pos[vd]);
        double db = (double)vec3_dist(m->pos[cur_b], m->pos[vd]);
        int32_t ok = 0;
        Vec2 pd = place_opposite_vertex(cur_pa, cur_pb, da, db, cur_ref, &ok);
        if (!ok) break;
        res.unfolded_hops++;

        /* Check if ray C -> pd splits obtuse angle (pa, C, pb) into acute sub-angles:
         * Since pa is at angle 0 and pb is at angle > pi/2 (< pi),
         * pd lies inside the acute sector opposite C iff dot(pa, pd) > 0? Wait:
         * In Kimmel-Sethian, the acute fan from C is strictly between the perpendicular
         * to CA (angle pi/2) and the perpendicular to CB (angle theta - pi/2)!
         * So pd is inside the valid acute section iff:
         *   dot(pa, pd) > 0 (angle(pa, pd) < pi/2) AND dot(pb, pd) > 0 (angle(pb, pd) < pi/2)! */
        double dot_a = v2_dot(pa, pd);
        double dot_b = v2_dot(pb, pd);
        if (dot_a > 0.0 && dot_b > 0.0) {
            AcuteStencil s0 = make_stencil(va, vd, pa, pd);
            AcuteStencil s1 = make_stencil(vd, vb, pd, pb);
            if (s0.valid) res.st[res.count++] = s0;
            if (s1.valid && res.count < 2) res.st[res.count++] = s1;
            return res;
        }

        /* Otherwise continue unfolding across whichever edge (cur_a, vd) or (cur_b, vd)
         * brackets the ray towards the acute sector! */
        double cross_a_d = v2_cross(pa, pd);
        double cross_b_d = v2_cross(pb, pd);
        /* Keep the sub-triangle that straddles the acute sector (where pa is at 0, pb at theta > pi/2) */
        prev_tri = cur_tri;
        cur_tri = next_tri;
        if (dot_a <= 0.0 && cross_a_d > 0.0) {
            /* pd is beyond pi/2 from pa toward pb: step across (cur_a, vd) */
            cur_ref = cur_pb;
            cur_b = vd;
            cur_pb = pd;
        } else {
            /* step across (vd, cur_b) */
            cur_ref = cur_pa;
            cur_a = vd;
            cur_pa = pd;
        }
        (void)cross_b_d;
    }

    return res;
}
