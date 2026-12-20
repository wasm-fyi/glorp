module gray_scott;

import grid;

struct PatternMetrics {
    double mean_u;
    double mean_v;
    double grad_energy;
    double min_val;
    double max_val;
    ulong active_cells;
    ulong field_hash;
}

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xff;
        h *= 1099511628211;
    }
    return h;
}

fn ulong hash_f64(ulong h, double x, double scale) {
    double s = x * scale;
    long q = (long)(s >= 0.0 ? s + 0.5 : s - 0.5);
    return fnv1a64_u64(h, (ulong)q);
}

fn void step_gray_scott(
    double* u_src, double* v_src,
    double* u_dst, double* v_dst,
    double du, double dv, double feed, double kill, double dt
) {
    const usz NX = grid::NX;
    const usz NY = grid::NY;

    for (usz y = 0; y < NY; y++) {
        usz ym = (y == 0) ? (NY - 1) : (y - 1);
        usz yp = (y + 1 == NY) ? 0 : (y + 1);
        usz row_m = ym * NX;
        usz row_c = y * NX;
        usz row_p = yp * NX;

        for (usz x = 0; x < NX; x++) {
            usz xm = (x == 0) ? (NX - 1) : (x - 1);
            usz xp = (x + 1 == NX) ? 0 : (x + 1);
            usz idx = row_c + x;

            double u = u_src[idx];
            double v = v_src[idx];

            // 9-point isotropic Laplacian stencil (weights: -1.0 center, 0.20 ortho, 0.05 diag)
            double lap_u =
                0.20 * (u_src[row_c + xm] + u_src[row_c + xp] + u_src[row_m + x] + u_src[row_p + x]) +
                0.05 * (u_src[row_m + xm] + u_src[row_m + xp] + u_src[row_p + xm] + u_src[row_p + xp]) -
                u;

            double lap_v =
                0.20 * (v_src[row_c + xm] + v_src[row_c + xp] + v_src[row_m + x] + v_src[row_p + x]) +
                0.05 * (v_src[row_m + xm] + v_src[row_m + xp] + v_src[row_p + xm] + v_src[row_p + xp]) -
                v;

            double uvv = u * v * v;
            double un = u + dt * (du * lap_u - uvv + feed * (1.0 - u));
            double vn = v + dt * (dv * lap_v + uvv - (feed + kill) * v);

            if (un < 0.0) un = 0.0;
            if (un > 1.0) un = 1.0;
            if (vn < 0.0) vn = 0.0;
            if (vn > 1.0) vn = 1.0;

            u_dst[idx] = un;
            v_dst[idx] = vn;
        }
    }
}

fn PatternMetrics compute_pattern_metrics(double* u, double* v) {
    PatternMetrics m;
    m.mean_u = 0.0;
    m.mean_v = 0.0;
    m.grad_energy = 0.0;
    m.min_val = 1e9;
    m.max_val = -1e9;
    m.active_cells = 0;
    m.field_hash = 14695981039346656037;

    const usz NX = grid::NX;
    const usz NY = grid::NY;

    for (usz y = 0; y < NY; y++) {
        usz yp = (y + 1 == NY) ? 0 : (y + 1);
        for (usz x = 0; x < NX; x++) {
            usz xp = (x + 1 == NX) ? 0 : (x + 1);
            usz idx = y * NX + x;
            double uc = u[idx];
            double vc = v[idx];
            m.mean_u += uc;
            m.mean_v += vc;
            if (uc < m.min_val) m.min_val = uc;
            if (vc < m.min_val) m.min_val = vc;
            if (uc > m.max_val) m.max_val = uc;
            if (vc > m.max_val) m.max_val = vc;
            if (vc > 0.15) m.active_cells += 1;

            double dvx = v[y * NX + xp] - vc;
            double dvy = v[yp * NX + x] - vc;
            m.grad_energy += dvx * dvx + dvy * dvy;

            if (((x + y) & 3) == 0) {
                m.field_hash = hash_f64(m.field_hash, uc, 1e6);
                m.field_hash = hash_f64(m.field_hash, vc, 1e6);
            }
        }
    }

    double inv_n = 1.0 / (double)grid::N_CELLS;
    m.mean_u *= inv_n;
    m.mean_v *= inv_n;
    return m;
}
