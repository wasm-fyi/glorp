#include "rod.hpp"

RodState *rod_create(int n_verts, bool closed, const RodParams &params) {
    RodState *rod = (RodState *)glorp_malloc(sizeof(RodState));
    rod->n_verts = n_verts;
    rod->n_edges = closed ? n_verts : (n_verts - 1);
    rod->closed = closed;
    rod->params = params;

    rod->pos = (Vec3 *)glorp_malloc(sizeof(Vec3) * n_verts);
    rod->vel = (Vec3 *)glorp_malloc(sizeof(Vec3) * n_verts);
    rod->prev_pos = (Vec3 *)glorp_malloc(sizeof(Vec3) * n_verts);
    rod->theta = (double *)glorp_malloc(sizeof(double) * rod->n_edges);
    rod->rest_len = (double *)glorp_malloc(sizeof(double) * rod->n_edges);
    rod->voronoi_len = (double *)glorp_malloc(sizeof(double) * n_verts);

    rod->ref_u = (Vec3 *)glorp_malloc(sizeof(Vec3) * rod->n_edges);
    rod->ref_v = (Vec3 *)glorp_malloc(sizeof(Vec3) * rod->n_edges);
    rod->tangent = (Vec3 *)glorp_malloc(sizeof(Vec3) * rod->n_edges);
    rod->m1 = (Vec3 *)glorp_malloc(sizeof(Vec3) * rod->n_edges);
    rod->m2 = (Vec3 *)glorp_malloc(sizeof(Vec3) * rod->n_edges);
    rod->ref_twist = (double *)glorp_malloc(sizeof(double) * n_verts);
    rod->kb = (Vec3 *)glorp_malloc(sizeof(Vec3) * n_verts);

    rod->pinned = (bool *)glorp_malloc(sizeof(bool) * n_verts);
    rod->pin_pos = (Vec3 *)glorp_malloc(sizeof(Vec3) * n_verts);
    rod->pin_theta = (bool *)glorp_malloc(sizeof(bool) * rod->n_edges);
    rod->pin_theta_v = (double *)glorp_malloc(sizeof(double) * rod->n_edges);

    for (int i = 0; i < n_verts; i++) {
        rod->pinned[i] = false;
        rod->vel[i] = v3(0.0, 0.0, 0.0);
        rod->prev_pos[i] = v3(0.0, 0.0, 0.0);
    }
    for (int i = 0; i < rod->n_edges; i++) {
        rod->theta[i] = 0.0;
        rod->pin_theta[i] = false;
        rod->pin_theta_v[i] = 0.0;
    }

    rod->n_dof = 3 * n_verts + rod->n_edges;
    rod->bw = 11;
    rod->grad = (double *)glorp_malloc(sizeof(double) * rod->n_dof);
    rod->step = (double *)glorp_malloc(sizeof(double) * rod->n_dof);
    rod->cand_pos_buf = (double *)glorp_malloc(sizeof(double) * rod->n_dof);
    rod->hess_band = (double *)glorp_malloc(sizeof(double) * (rod->bw + 1) * rod->n_dof);
    return rod;
}

double simd_dot_f64(const double *a, const double *b, int n) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        acc = wasm_f64x2_relaxed_madd(va, vb, acc);
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    for (; i < n; i++) sum += a[i] * b[i];
    return sum;
}

void simd_axpy_f64(double *y, double alpha, const double *x, int n) {
    v128_t va = wasm_f64x2_splat(alpha);
    int i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t vx = wasm_v128_load(x + i);
        v128_t vy = wasm_v128_load(y + i);
        wasm_v128_store(y + i, wasm_f64x2_relaxed_madd(va, vx, vy));
    }
    for (; i < n; i++) y[i] += alpha * x[i];
}

// Compute elastic + contact + inertial energy and exact gradient wrt (pos, theta)
double rod_compute_energy_and_grad(RodState *rod, double dt, bool dynamic_term, double *out_grad) {
    int n_v = rod->n_verts;
    int n_e = rod->n_edges;
    int n_dof = rod->n_dof;
    for (int i = 0; i < n_dof; i++) out_grad[i] = 0.0;

    double energy = 0.0;
    const RodParams &p = rod->params;

    // 1. Stretching energy and gradient
    for (int i = 0; i < n_e; i++) {
        int a = i;
        int b = (i + 1) % n_v;
        Vec3 e = v_sub(rod->pos[b], rod->pos[a]);
        double len = v_norm(e);
        double l0 = rod->rest_len[i];
        if (len < 1e-12) len = 1e-12;
        double strain = len / l0 - 1.0;
        energy += 0.5 * p.ks * l0 * strain * strain;

        Vec3 g = v_scale(e, p.ks * strain / len);
        out_grad[3 * a + 0] -= g.x;
        out_grad[3 * a + 1] -= g.y;
        out_grad[3 * a + 2] -= g.z;
        out_grad[3 * b + 0] += g.x;
        out_grad[3 * b + 1] += g.y;
        out_grad[3 * b + 2] += g.z;
    }

    // 2. Discrete Bishop-frame bending & twist energy and analytical gradients
    int start_v = rod->closed ? 0 : 1;
    int end_v = rod->closed ? n_v : (n_v - 1);
    for (int i = start_v; i < end_v; i++) {
        int e_prev = (i - 1 + n_e) % n_e;
        int e_next = i % n_e;
        int v_prev = (i - 1 + n_v) % n_v;
        int v_next = (i + 1) % n_v;

        Vec3 ep = v_sub(rod->pos[i], rod->pos[v_prev]);
        Vec3 en = v_sub(rod->pos[v_next], rod->pos[i]);
        double lp = v_norm(ep);
        double ln = v_norm(en);
        if (lp < 1e-12) lp = 1e-12;
        if (ln < 1e-12) ln = 1e-12;
        Vec3 tp = v_scale(ep, 1.0 / lp);
        Vec3 tn = v_scale(en, 1.0 / ln);
        double chi = 1.0 + v_dot(tp, tn);
        if (chi < 1e-6) chi = 1e-6;
        Vec3 kb = v_scale(v_cross(tp, tn), 2.0 / chi);

        // Material frame curvature components omega_1, omega_2 on adjacent edges
        Vec3 m1_avg = v_scale(v_add(rod->m1[e_prev], rod->m1[e_next]), 0.5);
        Vec3 m2_avg = v_scale(v_add(rod->m2[e_prev], rod->m2[e_next]), 0.5);
        double k1 = v_dot(kb, m2_avg);
        double k2 = -v_dot(kb, m1_avg);
        double v_len = rod->voronoi_len[i];

        energy += 0.5 * (p.kb1 * k1 * k1 + p.kb2 * k2 * k2) / v_len;

        // Twist energy using Bishop holonomy ref_twist[i]
        double twist = rod->theta[e_next] - rod->theta[e_prev] + rod->ref_twist[i];
        energy += 0.5 * p.kt * twist * twist / v_len;

        // Twist gradients wrt theta[e_prev], theta[e_next], and bending-twist coupling
        double dE_dtwist = p.kt * twist / v_len;
        out_grad[3 * n_v + e_prev] -= dE_dtwist;
        out_grad[3 * n_v + e_next] += dE_dtwist;

        // Material frame rotation coupling dE_bend/dtheta
        double dk1_dth = -v_dot(kb, m1_avg) * 0.5;
        double dk2_dth = -v_dot(kb, m2_avg) * 0.5;
        double dE_dth = (p.kb1 * k1 * dk1_dth + p.kb2 * k2 * dk2_dth) / v_len;
        out_grad[3 * n_v + e_prev] += dE_dth;
        out_grad[3 * n_v + e_next] += dE_dth;

        // Bending + twist-holonomy gradients wrt vertex positions v_prev, i, v_next
        Vec3 t_tilde = v_scale(v_add(tp, tn), 1.0 / chi);
        Vec3 m1_grad = v_scale(m2_avg, p.kb1 * k1 / v_len);
        Vec3 m2_grad = v_scale(m1_avg, -p.kb2 * k2 / v_len);
        Vec3 w_bend = v_add(m1_grad, m2_grad);

        // d(kb)/d(e_prev) and d(kb)/d(e_next) via Bergou et al. (2010)
        Vec3 d_ep = v_scale(v_add(v_scale(v_cross(tn, w_bend), -2.0 / chi),
                                  v_scale(t_tilde, -v_dot(kb, w_bend))), 1.0 / lp);
        Vec3 d_en = v_scale(v_add(v_scale(v_cross(tp, w_bend), 2.0 / chi),
                                  v_scale(t_tilde, -v_dot(kb, w_bend))), 1.0 / ln);

        // Holonomy gradient: d(ref_twist)/d(e_prev) = -kb / (2 lp), d(ref_twist)/d(e_next) = kb / (2 ln)
        Vec3 h_ep = v_scale(kb, -0.5 * dE_dtwist / lp);
        Vec3 h_en = v_scale(kb, 0.5 * dE_dtwist / ln);

        Vec3 g_ep = v_add(d_ep, h_ep);
        Vec3 g_en = v_add(d_en, h_en);

        out_grad[3 * v_prev + 0] -= g_ep.x;
        out_grad[3 * v_prev + 1] -= g_ep.y;
        out_grad[3 * v_prev + 2] -= g_ep.z;

        out_grad[3 * i + 0] += g_ep.x - g_en.x;
        out_grad[3 * i + 1] += g_ep.y - g_en.y;
        out_grad[3 * i + 2] += g_ep.z - g_en.z;

        out_grad[3 * v_next + 0] += g_en.x;
        out_grad[3 * v_next + 1] += g_en.y;
        out_grad[3 * v_next + 2] += g_en.z;
    }

    // 3. Excluded-volume self-contact repulsion for plectoneme coiling
    if (p.k_contact > 0.0) {
        double d_min = 2.0 * p.radius;
        double d_min2 = d_min * d_min;
        for (int i = 0; i < n_v; i++) {
            for (int j = i + 4; j < n_v; j++) {
                if (rod->closed && (n_v - (j - i) < 4)) continue;
                Vec3 diff = v_sub(rod->pos[j], rod->pos[i]);
                double dist2 = v_norm2(diff);
                if (dist2 < d_min2 && dist2 > 1e-14) {
                    double dist = sqrt(dist2);
                    double gap = d_min - dist;
                    energy += 0.5 * p.k_contact * gap * gap;
                    Vec3 g = v_scale(diff, -p.k_contact * gap / dist);
                    out_grad[3 * i + 0] -= g.x;
                    out_grad[3 * i + 1] -= g.y;
                    out_grad[3 * i + 2] -= g.z;
                    out_grad[3 * j + 0] += g.x;
                    out_grad[3 * j + 1] += g.y;
                    out_grad[3 * j + 2] += g.z;
                }
            }
        }
    }

    // 4. Implicit Euler inertial + Rayleigh damping term
    if (dynamic_term && dt > 0.0) {
        double inv_dt2 = 1.0 / (dt * dt);
        for (int i = 0; i < n_v; i++) {
            double m = p.mass_per_len * rod->voronoi_len[i];
            Vec3 pred = v_add(rod->prev_pos[i], v_scale(rod->vel[i], dt * (1.0 - p.damping)));
            Vec3 dx = v_sub(rod->pos[i], pred);
            energy += 0.5 * m * inv_dt2 * v_norm2(dx);
            Vec3 gi = v_scale(dx, m * inv_dt2);
            out_grad[3 * i + 0] += gi.x;
            out_grad[3 * i + 1] += gi.y;
            out_grad[3 * i + 2] += gi.z;
        }
    }

    // 5. Enforce Dirichlet pin constraints (zero gradient on pinned DOFs)
    for (int i = 0; i < n_v; i++) {
        if (rod->pinned[i]) {
            out_grad[3 * i + 0] = 0.0;
            out_grad[3 * i + 1] = 0.0;
            out_grad[3 * i + 2] = 0.0;
        }
    }
    for (int i = 0; i < n_e; i++) {
        if (rod->pin_theta[i]) {
            out_grad[3 * n_v + i] = 0.0;
        }
    }

    return energy;
}
