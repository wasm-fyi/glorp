#include "rod.hpp"

Vec3 parallel_transport(Vec3 u, Vec3 t_from, Vec3 t_to) {
    Vec3 b = v_cross(t_from, t_to);
    double b2 = v_norm2(b);
    if (b2 < 1e-24) {
        return v_normed(v_sub(u, v_scale(t_to, v_dot(u, t_to))));
    }
    double denom = 1.0 + v_dot(t_from, t_to);
    if (denom < 1e-12) {
        // Near 180-degree reversal: reflect orthogonally
        return v_normed(v_sub(u, v_scale(t_to, v_dot(u, t_to))));
    }
    // Exact Rodrigues parallel transport without trig:
    // u' = u + (b x u) + (b x (b x u)) / (1 + t_from . t_to)
    Vec3 bxu = v_cross(b, u);
    Vec3 bxbxu = v_cross(b, bxu);
    Vec3 res = v_add(u, v_add(bxu, v_scale(bxbxu, 1.0 / denom)));
    // Re-orthogonalize against t_to to eliminate drift
    res = v_sub(res, v_scale(t_to, v_dot(res, t_to)));
    return v_normed(res);
}

static inline double signed_angle_around(Vec3 u_from, Vec3 u_to, Vec3 axis) {
    double cos_a = v_dot(u_from, u_to);
    if (cos_a > 1.0) cos_a = 1.0;
    if (cos_a < -1.0) cos_a = -1.0;
    double sin_a = v_dot(v_cross(u_from, u_to), axis);
    return atan2(sin_a, cos_a);
}

static void update_material_frames(RodState *rod) {
    for (int i = 0; i < rod->n_edges; i++) {
        double c = cos(rod->theta[i]);
        double s = sin(rod->theta[i]);
        Vec3 u = rod->ref_u[i];
        Vec3 v = rod->ref_v[i];
        rod->m1[i] = v_add(v_scale(u, c), v_scale(v, s));
        rod->m2[i] = v_add(v_scale(u, -s), v_scale(v, c));
    }
}

void rod_init_bishop_frames(RodState *rod) {
    for (int i = 0; i < rod->n_edges; i++) {
        int j = (i + 1) % rod->n_verts;
        Vec3 e = v_sub(rod->pos[j], rod->pos[i]);
        rod->tangent[i] = v_normed(e);
    }

    // Choose initial reference frame orthogonal to tangent[0]
    Vec3 t0 = rod->tangent[0];
    Vec3 trial = (fabs(t0.x) < 0.8) ? v3(1.0, 0.0, 0.0) : v3(0.0, 1.0, 0.0);
    rod->ref_u[0] = v_normed(v_cross(t0, trial));
    rod->ref_v[0] = v_cross(t0, rod->ref_u[0]);

    for (int i = 1; i < rod->n_edges; i++) {
        rod->ref_u[i] = parallel_transport(rod->ref_u[i - 1], rod->tangent[i - 1], rod->tangent[i]);
        rod->ref_v[i] = v_cross(rod->tangent[i], rod->ref_u[i]);
    }
    for (int i = 0; i < rod->n_verts; i++) {
        rod->ref_twist[i] = 0.0;
        rod->kb[i] = v3(0.0, 0.0, 0.0);
    }
    update_material_frames(rod);
}

void rod_update_bishop_frames(RodState *rod) {
    Vec3 prev_t0 = rod->tangent[0];
    for (int i = 0; i < rod->n_edges; i++) {
        int j = (i + 1) % rod->n_verts;
        rod->tangent[i] = v_normed(v_sub(rod->pos[j], rod->pos[i]));
    }

    // Time-parallel transport edge 0's Bishop frame, then space-parallel transport along rod
    rod->ref_u[0] = parallel_transport(rod->ref_u[0], prev_t0, rod->tangent[0]);
    rod->ref_v[0] = v_cross(rod->tangent[0], rod->ref_u[0]);

    for (int i = 1; i < rod->n_edges; i++) {
        rod->ref_u[i] = parallel_transport(rod->ref_u[i - 1], rod->tangent[i - 1], rod->tangent[i]);
        rod->ref_v[i] = v_cross(rod->tangent[i], rod->ref_u[i]);
    }

    int start_v = rod->closed ? 0 : 1;
    int end_v = rod->closed ? rod->n_verts : (rod->n_verts - 1);
    for (int i = start_v; i < end_v; i++) {
        int e_prev = (i - 1 + rod->n_edges) % rod->n_edges;
        int e_next = i % rod->n_edges;
        Vec3 t_prev = rod->tangent[e_prev];
        Vec3 t_next = rod->tangent[e_next];
        double denom = 1.0 + v_dot(t_prev, t_next);
        if (denom < 1e-8) denom = 1e-8;
        rod->kb[i] = v_scale(v_cross(t_prev, t_next), 2.0 / denom);

        // Holonomy twist between transported ref_u[e_prev] and ref_u[e_next]
        Vec3 u_tr = parallel_transport(rod->ref_u[e_prev], t_prev, t_next);
        double d_ang = signed_angle_around(u_tr, rod->ref_u[e_next], t_next);
        // Unwrap smoothly relative to prior ref_twist[i]
        double diff = d_ang - rod->ref_twist[i];
        while (diff > M_PI) diff -= 2.0 * M_PI;
        while (diff < -M_PI) diff += 2.0 * M_PI;
        rod->ref_twist[i] += diff;
    }

    update_material_frames(rod);
}

double rod_compute_twist_and_writhe(const RodState *rod, double *out_tw, double *out_wr) {
    double tw = 0.0;
    int start_v = rod->closed ? 0 : 1;
    int end_v = rod->closed ? rod->n_verts : (rod->n_verts - 1);
    for (int i = start_v; i < end_v; i++) {
        int e_prev = (i - 1 + rod->n_edges) % rod->n_edges;
        int e_next = i % rod->n_edges;
        tw += (rod->theta[e_next] - rod->theta[e_prev] + rod->ref_twist[i]);
    }
    tw /= (2.0 * M_PI);

    // Gauss double-integral writhe approximation over discrete segments
    double wr = 0.0;
    for (int i = 0; i < rod->n_edges; i++) {
        Vec3 p1 = rod->pos[i];
        Vec3 p2 = rod->pos[(i + 1) % rod->n_verts];
        for (int j = i + 2; j < rod->n_edges; j++) {
            if (rod->closed && i == 0 && j == rod->n_edges - 1) continue;
            Vec3 p3 = rod->pos[j];
            Vec3 p4 = rod->pos[(j + 1) % rod->n_verts];
            Vec3 r13 = v_sub(p3, p1);
            Vec3 r14 = v_sub(p4, p1);
            Vec3 r23 = v_sub(p3, p2);
            Vec3 r24 = v_sub(p4, p2);
            Vec3 r12 = v_sub(p2, p1);
            Vec3 r34 = v_sub(p4, p3);

            Vec3 n1 = v_normed(v_cross(r13, r14));
            Vec3 n2 = v_normed(v_cross(r14, r24));
            Vec3 n3 = v_normed(v_cross(r24, r23));
            Vec3 n4 = v_normed(v_cross(r23, r13));

            double d12 = v_dot(n1, n2); if (d12 > 1.0) d12 = 1.0; if (d12 < -1.0) d12 = -1.0;
            double d23 = v_dot(n2, n3); if (d23 > 1.0) d23 = 1.0; if (d23 < -1.0) d23 = -1.0;
            double d34 = v_dot(n3, n4); if (d34 > 1.0) d34 = 1.0; if (d34 < -1.0) d34 = -1.0;
            double d41 = v_dot(n4, n1); if (d41 > 1.0) d41 = 1.0; if (d41 < -1.0) d41 = -1.0;

            auto pos0 = [](double x) { return x > 0.0 ? x : 0.0; };
            double omega = (M_PI * 0.5 - atan2(d12, sqrt(pos0(1.0 - d12 * d12))))
                         + (M_PI * 0.5 - atan2(d23, sqrt(pos0(1.0 - d23 * d23))))
                         + (M_PI * 0.5 - atan2(d34, sqrt(pos0(1.0 - d34 * d34))))
                         + (M_PI * 0.5 - atan2(d41, sqrt(pos0(1.0 - d41 * d41))));
            // Simpler signed solid angle via triple product sign
            double det = v_dot(v_cross(r34, r12), r13);
            double sgn = (det >= 0.0) ? 1.0 : -1.0;
            wr += 2.0 * sgn * fabs(omega) / (4.0 * M_PI);
        }
    }
    *out_tw = tw;
    *out_wr = wr;
    return tw + wr;
}
