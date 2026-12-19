module dlt;

import types;

fn types::Mat3 mat3_mul(types::Mat3* a, types::Mat3* b) {
    types::Mat3 res;
    for (uint r = 0; r < 3; r++) {
        for (uint c = 0; c < 3; c++) {
            double s = 0.0;
            for (uint k = 0; k < 3; k++) {
                s += a.m[r * 3 + k] * b.m[k * 3 + c];
            }
            res.m[r * 3 + c] = s;
        }
    }
    return res;
}

fn bool mat3_invert(types::Mat3* a, types::Mat3* inv) {
    double* m = &a.m[0];
    double c00 = m[4] * m[8] - m[5] * m[7];
    double c01 = m[5] * m[6] - m[3] * m[8];
    double c02 = m[3] * m[7] - m[4] * m[6];

    double det = m[0] * c00 + m[1] * c01 + m[2] * c02;
    if (types::fabs_d(det) < 1.0e-18) return false;
    double id = 1.0 / det;

    inv.m[0] = c00 * id;
    inv.m[1] = (m[2] * m[7] - m[1] * m[8]) * id;
    inv.m[2] = (m[1] * m[5] - m[2] * m[4]) * id;

    inv.m[3] = c01 * id;
    inv.m[4] = (m[0] * m[8] - m[2] * m[6]) * id;
    inv.m[5] = (m[2] * m[3] - m[0] * m[5]) * id;

    inv.m[6] = c02 * id;
    inv.m[7] = (m[1] * m[6] - m[0] * m[7]) * id;
    inv.m[8] = (m[0] * m[4] - m[1] * m[3]) * id;
    return true;
}

// Hartley isotropic normalization: centroid -> (0,0), RMS distance -> sqrt(2)
fn bool compute_norm_transform(types::Point2f* pts, uint n, types::Mat3* t_mat) {
    if (n == 0) return false;
    double mx = 0.0;
    double my = 0.0;
    for (uint i = 0; i < n; i++) {
        mx += (double)pts[i].x;
        my += (double)pts[i].y;
    }
    mx /= (double)n;
    my /= (double)n;

    double dist_sum = 0.0;
    for (uint i = 0; i < n; i++) {
        double dx = (double)pts[i].x - mx;
        double dy = (double)pts[i].y - my;
        dist_sum += types::sqrt_d(dx * dx + dy * dy);
    }
    double mean_d = dist_sum / (double)n;
    if (mean_d < 1.0e-9) return false;

    double s = 1.4142135623730951 / mean_d;
    t_mat.m[0] = s;   t_mat.m[1] = 0.0; t_mat.m[2] = -s * mx;
    t_mat.m[3] = 0.0; t_mat.m[4] = s;   t_mat.m[5] = -s * my;
    t_mat.m[6] = 0.0; t_mat.m[7] = 0.0; t_mat.m[8] = 1.0;
    return true;
}

// Symmetric 9x9 Jacobi eigensolver returning the eigenvector with smallest eigenvalue.
fn void smallest_eigvec_9x9(double[81]* ata, double[9]* out_vec) {
    double[81] a = *ata;
    double[81] v;
    for (uint i = 0; i < 81; i++) v[i] = 0.0;
    for (uint i = 0; i < 9; i++) v[i * 9 + i] = 1.0;

    for (uint sweep = 0; sweep < 14; sweep++) {
        for (uint p = 0; p < 8; p++) {
            for (uint q = p + 1; q < 9; q++) {
                double apq = a[p * 9 + q];
                if (types::fabs_d(apq) < 1.0e-15) continue;

                double app = a[p * 9 + p];
                double aqq = a[q * 9 + q];
                double tau = (aqq - app) / (2.0 * apq);
                double t;
                if (tau >= 0.0) {
                    t = 1.0 / (tau + types::sqrt_d(1.0 + tau * tau));
                } else {
                    t = -1.0 / (-tau + types::sqrt_d(1.0 + tau * tau));
                }
                double c = 1.0 / types::sqrt_d(1.0 + t * t);
                double s = t * c;

                a[p * 9 + p] = app - t * apq;
                a[q * 9 + q] = aqq + t * apq;
                a[p * 9 + q] = 0.0;
                a[q * 9 + p] = 0.0;

                for (uint r = 0; r < 9; r++) {
                    if (r != p && r != q) {
                        double arp = a[r * 9 + p];
                        double arq = a[r * 9 + q];
                        a[r * 9 + p] = c * arp - s * arq;
                        a[p * 9 + r] = a[r * 9 + p];
                        a[r * 9 + q] = s * arp + c * arq;
                        a[q * 9 + r] = a[r * 9 + q];
                    }
                }

                for (uint r = 0; r < 9; r++) {
                    double vrp = v[r * 9 + p];
                    double vrq = v[r * 9 + q];
                    v[r * 9 + p] = c * vrp - s * vrq;
                    v[r * 9 + q] = s * vrp + c * vrq;
                }
            }
        }
    }

    uint best_idx = 0;
    double best_eval = a[0];
    for (uint i = 1; i < 9; i++) {
        double ev = a[i * 9 + i];
        if (ev < best_eval) {
            best_eval = ev;
            best_idx = i;
        }
    }
    for (uint r = 0; r < 9; r++) {
        (*out_vec)[r] = v[r * 9 + best_idx];
    }
}

// Normalized Direct Linear Transform (DLT) homography solver for N >= 4 correspondences.
fn bool solve_normalized_dlt(
    types::Point2f* src_pts,
    types::Point2f* dst_pts,
    uint n,
    types::Mat3* out_h
) {
    if (n < 4) return false;

    types::Mat3 t1;
    types::Mat3 t2;
    if (!compute_norm_transform(src_pts, n, &t1)) return false;
    if (!compute_norm_transform(dst_pts, n, &t2)) return false;

    double[81] ata;
    for (uint i = 0; i < 81; i++) ata[i] = 0.0;

    for (uint i = 0; i < n; i++) {
        double x = t1.m[0] * (double)src_pts[i].x + t1.m[2];
        double y = t1.m[4] * (double)src_pts[i].y + t1.m[5];
        double u = t2.m[0] * (double)dst_pts[i].x + t2.m[2];
        double v = t2.m[4] * (double)dst_pts[i].y + t2.m[5];

        double[9] row0 = { -x, -y, -1.0, 0.0, 0.0, 0.0, u * x, u * y, u };
        double[9] row1 = { 0.0, 0.0, 0.0, -x, -y, -1.0, v * x, v * y, v };

        for (uint r = 0; r < 9; r++) {
            double a0r = row0[r];
            double a1r = row1[r];
            for (uint c = r; c < 9; c++) {
                ata[r * 9 + c] += a0r * row0[c] + a1r * row1[c];
            }
        }
    }
    for (uint r = 0; r < 9; r++) {
        for (uint c = 0; c < r; c++) {
            ata[r * 9 + c] = ata[c * 9 + r];
        }
    }

    double[9] h_vec;
    smallest_eigvec_9x9(&ata, &h_vec);

    types::Mat3 h_norm;
    for (uint i = 0; i < 9; i++) h_norm.m[i] = h_vec[i];

    types::Mat3 t2_inv;
    if (!mat3_invert(&t2, &t2_inv)) return false;

    types::Mat3 tmp = mat3_mul(&h_norm, &t1);
    types::Mat3 h = mat3_mul(&t2_inv, &tmp);

    double scale = h.m[8];
    if (types::fabs_d(scale) < 1.0e-12) return false;
    double inv_s = 1.0 / scale;
    for (uint i = 0; i < 9; i++) out_h.m[i] = h.m[i] * inv_s;
    return true;
}
