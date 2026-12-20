module hessenberg_qr;

import mem;

const uint MAX_M = 24;

struct EigenList {
    uint m;
    double[MAX_M] re;
    double[MAX_M] im;
    double[MAX_M] y_re; // bottom-row component |Y[m-1, j]| for residual estimate
    double[MAX_M] y_im;
    double[MAX_M * MAX_M] vr; // full Ritz eigenvectors in H-basis (re or real part)
    double[MAX_M * MAX_M] vi; // imag part for complex Ritz vectors
}

fn void givens(double a, double b, double* c_out, double* s_out) {
    if (b == 0.0) {
        *c_out = 1.0;
        *s_out = 0.0;
        return;
    }
    if (a == 0.0) {
        *c_out = 0.0;
        *s_out = b >= 0.0 ? 1.0 : -1.0;
        return;
    }
    double r = mem::hypot_d(a, b);
    *c_out = a / r;
    *s_out = b / r;
}

// Compute Householder vector v (v[0] = 1) and tau for x[0..len-1]
fn void householder3(double x0, double x1, double x2, double* v1, double* v2, double* tau) {
    double s = x1 * x1 + x2 * x2;
    if (s == 0.0) {
        *v1 = 0.0;
        *v2 = 0.0;
        *tau = 0.0;
        return;
    }
    double norm_x = mem::sqrt_d(x0 * x0 + s);
    double beta = x0 <= 0.0 ? norm_x : -norm_x;
    double denom = x0 - beta;
    if (mem::fabs_d(denom) < 1e-300) {
        *v1 = 0.0;
        *v2 = 0.0;
        *tau = 0.0;
        return;
    }
    double u1 = x1 / denom;
    double u2 = x2 / denom;
    *v1 = u1;
    *v2 = u2;
    *tau = 2.0 / (1.0 + u1 * u1 + u2 * u2);
}

// Apply single real implicit QR shift mu to upper Hessenberg H (m x m)
// and accumulate orthogonal transformation into Q (m x m): H <- G^T H G, Q <- Q G
fn void apply_real_shift(double* h, double* q, uint m, double mu) {
    if (m < 2) return;
    double c = 1.0;
    double s = 0.0;
    givens(h[0 * MAX_M + 0] - mu, h[1 * MAX_M + 0], &c, &s);

    // Apply G^T on left to rows 0,1
    for (uint col = 0; col < m; col++) {
        double a = h[0 * MAX_M + col];
        double b = h[1 * MAX_M + col];
        h[0 * MAX_M + col] = c * a + s * b;
        h[1 * MAX_M + col] = -s * a + c * b;
    }
    // Apply G on right to cols 0,1 (rows 0..min(2, m-1))
    uint rmax = m < 3 ? m : 3;
    for (uint row = 0; row < rmax; row++) {
        double a = h[row * MAX_M + 0];
        double b = h[row * MAX_M + 1];
        h[row * MAX_M + 0] = c * a + s * b;
        h[row * MAX_M + 1] = -s * a + c * b;
    }
    // Accumulate Q <- Q * G
    for (uint row = 0; row < m; row++) {
        double a = q[row * MAX_M + 0];
        double b = q[row * MAX_M + 1];
        q[row * MAX_M + 0] = c * a + s * b;
        q[row * MAX_M + 1] = -s * a + c * b;
    }

    // Chase bulge down subdiagonal
    for (uint i = 0; i + 2 < m; i++) {
        givens(h[(i + 1) * MAX_M + i], h[(i + 2) * MAX_M + i], &c, &s);
        for (uint col = i; col < m; col++) {
            double a = h[(i + 1) * MAX_M + col];
            double b = h[(i + 2) * MAX_M + col];
            h[(i + 1) * MAX_M + col] = c * a + s * b;
            h[(i + 2) * MAX_M + col] = -s * a + c * b;
        }
        h[(i + 2) * MAX_M + i] = 0.0;

        uint rlim = (i + 4 < m) ? (i + 4) : m;
        for (uint row = 0; row < rlim; row++) {
            double a = h[row * MAX_M + (i + 1)];
            double b = h[row * MAX_M + (i + 2)];
            h[row * MAX_M + (i + 1)] = c * a + s * b;
            h[row * MAX_M + (i + 2)] = -s * a + c * b;
        }
        for (uint row = 0; row < m; row++) {
            double a = q[row * MAX_M + (i + 1)];
            double b = q[row * MAX_M + (i + 2)];
            q[row * MAX_M + (i + 1)] = c * a + s * b;
            q[row * MAX_M + (i + 2)] = -s * a + c * b;
        }
    }
}

// Apply Francis double shift with trace s = tr, det d = det on submatrix [p..q_end]
fn void apply_double_shift_step(double* h, double* z, uint m, uint p_start, uint q_end, double s_tr, double d_det) {
    uint len = q_end - p_start + 1;
    if (len < 2) return;
    if (len == 2) {
        // Fallback single step on 2x2 using 2x2 Givens
        double c = 1.0;
        double s = 0.0;
        double x0 = h[p_start * MAX_M + p_start] * (h[p_start * MAX_M + p_start] - s_tr)
                  + h[p_start * MAX_M + (p_start + 1)] * h[(p_start + 1) * MAX_M + p_start] + d_det;
        double x1 = h[(p_start + 1) * MAX_M + p_start] * (h[p_start * MAX_M + p_start] + h[(p_start + 1) * MAX_M + (p_start + 1)] - s_tr);
        givens(x0, x1, &c, &s);
        for (uint col = p_start; col < m; col++) {
            double a = h[p_start * MAX_M + col];
            double b = h[(p_start + 1) * MAX_M + col];
            h[p_start * MAX_M + col] = c * a + s * b;
            h[(p_start + 1) * MAX_M + col] = -s * a + c * b;
        }
        for (uint row = 0; row <= q_end; row++) {
            double a = h[row * MAX_M + p_start];
            double b = h[row * MAX_M + (p_start + 1)];
            h[row * MAX_M + p_start] = c * a + s * b;
            h[row * MAX_M + (p_start + 1)] = -s * a + c * b;
        }
        for (uint row = 0; row < m; row++) {
            double a = z[row * MAX_M + p_start];
            double b = z[row * MAX_M + (p_start + 1)];
            z[row * MAX_M + p_start] = c * a + s * b;
            z[row * MAX_M + (p_start + 1)] = -s * a + c * b;
        }
        return;
    }

    // First column of M = H^2 - s*H + d*I on active submatrix starting at p_start
    double h00 = h[p_start * MAX_M + p_start];
    double h01 = h[p_start * MAX_M + (p_start + 1)];
    double h10 = h[(p_start + 1) * MAX_M + p_start];
    double h11 = h[(p_start + 1) * MAX_M + (p_start + 1)];
    double h21 = h[(p_start + 2) * MAX_M + (p_start + 1)];

    double x = h00 * (h00 - s_tr) + h01 * h10 + d_det;
    double y = h10 * (h00 + h11 - s_tr);
    double w = h10 * h21;

    for (uint k = p_start; k < q_end; k++) {
        bool three = (k + 2 <= q_end);
        if (three) {
            double v1 = 0.0;
            double v2 = 0.0;
            double tau = 0.0;
            householder3(x, y, w, &v1, &v2, &tau);
            if (tau != 0.0) {
                uint cstart = (k > p_start) ? (k - 1) : p_start;
                for (uint col = cstart; col < m; col++) {
                    double dot = h[k * MAX_M + col] + v1 * h[(k + 1) * MAX_M + col] + v2 * h[(k + 2) * MAX_M + col];
                    double t = tau * dot;
                    h[k * MAX_M + col] -= t;
                    h[(k + 1) * MAX_M + col] -= t * v1;
                    h[(k + 2) * MAX_M + col] -= t * v2;
                }
                uint rlim = (k + 4 <= q_end) ? (k + 4) : (q_end + 1);
                for (uint row = 0; row < rlim; row++) {
                    double dot = h[row * MAX_M + k] + v1 * h[row * MAX_M + (k + 1)] + v2 * h[row * MAX_M + (k + 2)];
                    double t = tau * dot;
                    h[row * MAX_M + k] -= t;
                    h[row * MAX_M + (k + 1)] -= t * v1;
                    h[row * MAX_M + (k + 2)] -= t * v2;
                }
                for (uint row = 0; row < m; row++) {
                    double dot = z[row * MAX_M + k] + v1 * z[row * MAX_M + (k + 1)] + v2 * z[row * MAX_M + (k + 2)];
                    double t = tau * dot;
                    z[row * MAX_M + k] -= t;
                    z[row * MAX_M + (k + 1)] -= t * v1;
                    z[row * MAX_M + (k + 2)] -= t * v2;
                }
            }
            if (k > p_start) {
                h[(k + 1) * MAX_M + (k - 1)] = 0.0;
                h[(k + 2) * MAX_M + (k - 1)] = 0.0;
            }
        } else {
            double c = 1.0;
            double s = 0.0;
            givens(x, y, &c, &s);
            uint cstart = (k > p_start) ? (k - 1) : p_start;
            for (uint col = cstart; col < m; col++) {
                double a = h[k * MAX_M + col];
                double b = h[(k + 1) * MAX_M + col];
                h[k * MAX_M + col] = c * a + s * b;
                h[(k + 1) * MAX_M + col] = -s * a + c * b;
            }
            for (uint row = 0; row <= q_end; row++) {
                double a = h[row * MAX_M + k];
                double b = h[row * MAX_M + (k + 1)];
                h[row * MAX_M + k] = c * a + s * b;
                h[row * MAX_M + (k + 1)] = -s * a + c * b;
            }
            for (uint row = 0; row < m; row++) {
                double a = z[row * MAX_M + k];
                double b = z[row * MAX_M + (k + 1)];
                z[row * MAX_M + k] = c * a + s * b;
                z[row * MAX_M + (k + 1)] = -s * a + c * b;
            }
            if (k > p_start) {
                h[(k + 1) * MAX_M + (k - 1)] = 0.0;
            }
        }

        if (k + 1 < q_end) {
            x = h[(k + 1) * MAX_M + k];
            y = h[(k + 2) * MAX_M + k];
            w = (k + 3 <= q_end) ? h[(k + 3) * MAX_M + k] : 0.0;
        }
    }
}

// Compute real Schur decomposition of upper Hessenberg H (m x m) -> T (in-place in t) and Schur Z,
// then extract eigenvalues and eigenvectors of H.
fn void compute_ritz_pairs(double* h_in, uint m, double* t_buf, double* z_buf, EigenList* out) {
    out.m = m;
    for (uint r = 0; r < m; r++) {
        for (uint c = 0; c < m; c++) {
            t_buf[r * MAX_M + c] = h_in[r * MAX_M + c];
            z_buf[r * MAX_M + c] = (r == c) ? 1.0 : 0.0;
        }
    }

    if (m == 0) return;

    const double EPS = 2.220446049250313e-16;
    uint q = m - 1;
    uint iter = 0;
    uint total_iter = 0;

    while (q > 0 && total_iter < 60 * m) {
        // Check deflation along subdiagonal
        uint p = q;
        while (p > 0) {
            double tst = mem::fabs_d(t_buf[(p - 1) * MAX_M + (p - 1)]) + mem::fabs_d(t_buf[p * MAX_M + p]);
            if (tst == 0.0) tst = 1.0;
            if (mem::fabs_d(t_buf[p * MAX_M + (p - 1)]) <= EPS * tst) {
                t_buf[p * MAX_M + (p - 1)] = 0.0;
                break;
            }
            p--;
        }

        if (p == q) {
            // 1x1 block deflated
            q--;
            iter = 0;
            continue;
        }
        if (p + 1 == q) {
            // 2x2 block: check if it has real eigenvalues; if so, we can keep or standardize
            double a00 = t_buf[p * MAX_M + p];
            double a01 = t_buf[p * MAX_M + q];
            double a10 = t_buf[q * MAX_M + p];
            double a11 = t_buf[q * MAX_M + q];
            double tr = a00 + a11;
            double diff = a00 - a11;
            double disc = diff * diff + 4.0 * a01 * a10;
            if (disc < 0.0) {
                // Complex conjugate 2x2 Schur block deflated
                if (q >= 2) { q -= 2; } else { break; }
                iter = 0;
                continue;
            }
        }

        iter++;
        total_iter++;

        double s_tr;
        double d_det;
        if (iter == 10 || iter == 20) {
            // Exceptional Wilkinson-like ad-hoc shift to break stagnation
            double ex = mem::fabs_d(t_buf[q * MAX_M + (q - 1)]) + (q >= 2 ? mem::fabs_d(t_buf[(q - 1) * MAX_M + (q - 2)]) : 0.0);
            s_tr = 1.5 * ex + 2.0 * t_buf[q * MAX_M + q];
            d_det = (t_buf[q * MAX_M + q] + 0.75 * ex) * (t_buf[q * MAX_M + q] + 0.75 * ex);
        } else {
            double a00 = t_buf[(q - 1) * MAX_M + (q - 1)];
            double a01 = t_buf[(q - 1) * MAX_M + q];
            double a10 = t_buf[q * MAX_M + (q - 1)];
            double a11 = t_buf[q * MAX_M + q];
            s_tr = a00 + a11;
            d_det = a00 * a11 - a01 * a10;
        }

        apply_double_shift_step(t_buf, z_buf, m, p, q, s_tr, d_det);
    }

    // Extract eigenvalues and eigenvectors of quasi-triangular T
    uint j = 0;
    while (j < m) {
        bool is_2x2 = false;
        if (j + 1 < m) {
            double sub = mem::fabs_d(t_buf[(j + 1) * MAX_M + j]);
            double ref = mem::fabs_d(t_buf[j * MAX_M + j]) + mem::fabs_d(t_buf[(j + 1) * MAX_M + (j + 1)]);
            if (ref == 0.0) ref = 1.0;
            if (sub > EPS * ref * 100.0) {
                is_2x2 = true;
            }
        }

        if (!is_2x2) {
            double lam = t_buf[j * MAX_M + j];
            out.re[j] = lam;
            out.im[j] = 0.0;

            // Back-solve (T - lam * I) * x = 0 with x[j] = 1
            double[MAX_M] x;
            for (uint r = 0; r < m; r++) x[r] = 0.0;
            x[j] = 1.0;
            for (int r = (int)j - 1; r >= 0; r--) {
                double rhs = 0.0;
                for (uint c = (uint)r + 1; c <= j; c++) {
                    rhs -= t_buf[(uint)r * MAX_M + c] * x[c];
                }
                double diag = t_buf[(uint)r * MAX_M + (uint)r] - lam;
                if (mem::fabs_d(diag) < 1e-14) diag = diag >= 0.0 ? 1e-14 : -1e-14;
                x[r] = rhs / diag;
            }
            // Lift via Z: y = Z * x and normalize
            double nrm2 = 0.0;
            for (uint r = 0; r < m; r++) {
                double sum = 0.0;
                for (uint c = 0; c <= j; c++) {
                    sum += z_buf[r * MAX_M + c] * x[c];
                }
                out.vr[j * MAX_M + r] = sum;
                out.vi[j * MAX_M + r] = 0.0;
                nrm2 += sum * sum;
            }
            double nrm = mem::sqrt_d(nrm2);
            if (nrm > 0.0) {
                double inv = 1.0 / nrm;
                for (uint r = 0; r < m; r++) out.vr[j * MAX_M + r] *= inv;
            }
            out.y_re[j] = out.vr[j * MAX_M + (m - 1)];
            out.y_im[j] = 0.0;
            j += 1;
        } else {
            double a00 = t_buf[j * MAX_M + j];
            double a01 = t_buf[j * MAX_M + (j + 1)];
            double a10 = t_buf[(j + 1) * MAX_M + j];
            double a11 = t_buf[(j + 1) * MAX_M + (j + 1)];
            double mu_re = 0.5 * (a00 + a11);
            double diff = 0.5 * (a00 - a11);
            double disc = diff * diff + a01 * a10;

            if (disc >= 0.0) {
                double sq = mem::sqrt_d(disc);
                double l1 = mu_re + sq;
                double l2 = mu_re - sq;
                out.re[j] = l1;
                out.im[j] = 0.0;
                out.re[j + 1] = l2;
                out.im[j + 1] = 0.0;

                // Solve for both real eigenvectors of 2x2 block + upper rows
                for (uint pass = 0; pass < 2; pass++) {
                    uint ej = j + pass;
                    double lam = (pass == 0) ? l1 : l2;
                    double[MAX_M] x;
                    for (uint r = 0; r < m; r++) x[r] = 0.0;
                    if (mem::fabs_d(a01) >= mem::fabs_d(a10)) {
                        x[j] = a01;
                        x[j + 1] = lam - a00;
                    } else {
                        x[j] = lam - a11;
                        x[j + 1] = a10;
                    }
                    if (x[j] == 0.0 && x[j + 1] == 0.0) x[j] = 1.0;

                    for (int r = (int)j - 1; r >= 0; r--) {
                        double rhs = 0.0;
                        for (uint c = (uint)r + 1; c <= j + 1; c++) {
                            rhs -= t_buf[(uint)r * MAX_M + c] * x[c];
                        }
                        double diag = t_buf[(uint)r * MAX_M + (uint)r] - lam;
                        if (mem::fabs_d(diag) < 1e-14) diag = diag >= 0.0 ? 1e-14 : -1e-14;
                        x[r] = rhs / diag;
                    }
                    double nrm2 = 0.0;
                    for (uint r = 0; r < m; r++) {
                        double sum = 0.0;
                        for (uint c = 0; c <= j + 1; c++) {
                            sum += z_buf[r * MAX_M + c] * x[c];
                        }
                        out.vr[ej * MAX_M + r] = sum;
                        out.vi[ej * MAX_M + r] = 0.0;
                        nrm2 += sum * sum;
                    }
                    double nrm = mem::sqrt_d(nrm2);
                    if (nrm > 0.0) {
                        double inv = 1.0 / nrm;
                        for (uint r = 0; r < m; r++) out.vr[ej * MAX_M + r] *= inv;
                    }
                    out.y_re[ej] = out.vr[ej * MAX_M + (m - 1)];
                    out.y_im[ej] = 0.0;
                }
            } else {
                double mu_im = mem::sqrt_d(-disc);
                out.re[j] = mu_re;
                out.im[j] = mu_im;
                out.re[j + 1] = mu_re;
                out.im[j + 1] = -mu_im;

                // Complex eigenvector for (mu_re + i * mu_im)
                double[MAX_M] xr;
                double[MAX_M] xi;
                for (uint r = 0; r < m; r++) {
                    xr[r] = 0.0;
                    xi[r] = 0.0;
                }
                if (mem::fabs_d(a01) >= mem::fabs_d(a10)) {
                    xr[j] = a01;
                    xi[j] = 0.0;
                    xr[j + 1] = mu_re - a00;
                    xi[j + 1] = mu_im;
                } else {
                    xr[j] = mu_re - a11;
                    xi[j] = mu_im;
                    xr[j + 1] = a10;
                    xi[j + 1] = 0.0;
                }
                // Back-solve complex system (T - (mu_re + i*mu_im) I) x = 0
                for (int r = (int)j - 1; r >= 0; r--) {
                    double rhs_r = 0.0;
                    double rhs_i = 0.0;
                    for (uint c = (uint)r + 1; c <= j + 1; c++) {
                        double trc = t_buf[(uint)r * MAX_M + c];
                        rhs_r -= trc * xr[c];
                        rhs_i -= trc * xi[c];
                    }
                    double dr = t_buf[(uint)r * MAX_M + (uint)r] - mu_re;
                    double di = -mu_im;
                    double denom = dr * dr + di * di;
                    if (denom < 1e-28) denom = 1e-28;
                    xr[r] = (rhs_r * dr + rhs_i * di) / denom;
                    xi[r] = (rhs_i * dr - rhs_r * di) / denom;
                }

                // Lift via Z and normalize
                double nrm2 = 0.0;
                for (uint r = 0; r < m; r++) {
                    double sr = 0.0;
                    double si = 0.0;
                    for (uint c = 0; c <= j + 1; c++) {
                        double zrc = z_buf[r * MAX_M + c];
                        sr += zrc * xr[c];
                        si += zrc * xi[c];
                    }
                    out.vr[j * MAX_M + r] = sr;
                    out.vi[j * MAX_M + r] = si;
                    nrm2 += sr * sr + si * si;
                }
                double nrm = mem::sqrt_d(nrm2);
                if (nrm > 0.0) {
                    double inv = 1.0 / nrm;
                    for (uint r = 0; r < m; r++) {
                        out.vr[j * MAX_M + r] *= inv;
                        out.vi[j * MAX_M + r] *= inv;
                        out.vr[(j + 1) * MAX_M + r] = out.vr[j * MAX_M + r];
                        out.vi[(j + 1) * MAX_M + r] = -out.vi[j * MAX_M + r];
                    }
                }
                out.y_re[j] = out.vr[j * MAX_M + (m - 1)];
                out.y_im[j] = out.vi[j * MAX_M + (m - 1)];
                out.y_re[j + 1] = out.vr[(j + 1) * MAX_M + (m - 1)];
                out.y_im[j + 1] = out.vi[(j + 1) * MAX_M + (m - 1)];
            }
            j += 2;
        }
    }
}
