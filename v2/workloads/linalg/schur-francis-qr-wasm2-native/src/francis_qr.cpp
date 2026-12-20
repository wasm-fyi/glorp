#include "francis_qr.hpp"

namespace schur {

void dlanv2_standardize(
    double& a, double& b, double& c, double& d,
    double& rt1r, double& rt1i, double& rt2r, double& rt2i,
    double& cs, double& sn
) {
    if (c == 0.0) {
        cs = 1.0;
        sn = 0.0;
    } else if (b == 0.0) {
        cs = 0.0;
        sn = 1.0;
        double temp = d;
        d = a;
        a = temp;
        b = -c;
        c = 0.0;
    } else if ((a - d) == 0.0 && ((b >= 0.0) != (c >= 0.0))) {
        cs = 1.0;
        sn = 0.0;
    } else {
        double temp = a - d;
        double p = 0.5 * temp;
        double bcmax = dmax(dabs(b), dabs(c));
        double bcmis = dmin(dabs(b), dabs(c)) * dsign(1.0, b) * dsign(1.0, c);
        double scale = dmax(dabs(p), bcmax);
        double z = (p / scale) * p + (bcmax / scale) * bcmis;

        if (z >= 4.0 * kEps) {
            /* Real eigenvalues: compute triangularizing rotation */
            z = p + dsign(sqrt(scale) * sqrt(z), p);
            a = d + z;
            d = d - (bcmax / z) * bcmis;
            double tau = hypot_safe(c, z);
            cs = z / tau;
            sn = c / tau;
            b = b - c;
            c = 0.0;
        } else {
            /* Complex or nearly equal real eigenvalues: equalize diagonal first */
            double sigma = b + c;
            double tau = hypot_safe(sigma, temp);
            cs = sqrt(0.5 * (1.0 + dabs(sigma) / tau));
            sn = -(p / (tau * cs)) * dsign(1.0, sigma);

            double aa = a * cs + b * sn;
            double bb = -a * sn + b * cs;
            double cc = c * cs + d * sn;
            double dd = -c * sn + d * cs;

            a = aa * cs + cc * sn;
            b = bb * cs + dd * sn;
            c = -aa * sn + cc * cs;
            d = -bb * sn + dd * cs;

            double avg = 0.5 * (a + d);
            a = avg;
            d = avg;

            if (c != 0.0) {
                if (b != 0.0) {
                    if ((b >= 0.0) == (c >= 0.0)) {
                        /* Actually real eigenvalues: reduce to upper triangular */
                        double sab = sqrt(dabs(b));
                        double sac = sqrt(dabs(c));
                        double pp = dsign(sab * sac, c);
                        double t2 = 1.0 / sqrt(dabs(b + c));
                        a = avg + pp;
                        d = avg - pp;
                        b = b - c;
                        c = 0.0;
                        double cs1 = sab * t2;
                        double sn1 = sac * t2;
                        double t_cs = cs * cs1 - sn * sn1;
                        sn = cs * sn1 + sn * cs1;
                        cs = t_cs;
                    }
                } else {
                    b = -c;
                    c = 0.0;
                    double t_cs = cs;
                    cs = -sn;
                    sn = t_cs;
                }
            }
        }
    }

    rt1r = a;
    rt2r = d;
    if (c == 0.0) {
        rt1i = 0.0;
        rt2i = 0.0;
    } else {
        rt1i = sqrt(dabs(b)) * sqrt(dabs(c));
        rt2i = -rt1i;
    }
}

/* Apply 2x2 Givens similarity [cs sn; -sn cs] to T and Z around rows/cols (k, k+1) */
static void apply_givens_similarity(DenseMatrix& T, DenseMatrix& Z, int k, double cs, double sn) {
    int n = T.n;
    /* Left multiply rows k, k+1 for cols k+2..n-1 (the 2x2 block itself is already updated) */
    for (int j = k + 2; j < n; ++j) {
        double t1 = T(k, j);
        double t2 = T(k + 1, j);
        T(k, j) = cs * t1 + sn * t2;
        T(k + 1, j) = -sn * t1 + cs * t2;
    }
    /* Right multiply cols k, k+1 for rows 0..k-1 */
    for (int i = 0; i < k; ++i) {
        double t1 = T(i, k);
        double t2 = T(i, k + 1);
        T(i, k) = cs * t1 + sn * t2;
        T(i, k + 1) = -sn * t1 + cs * t2;
    }
    /* Accumulate into Schur vectors Z(:, k) and Z(:, k+1) */
    for (int i = 0; i < n; ++i) {
        double z1 = Z(i, k);
        double z2 = Z(i, k + 1);
        Z(i, k) = cs * z1 + sn * z2;
        Z(i, k + 1) = -sn * z1 + cs * z2;
    }
}

/* Generate 2- or 3-element Householder reflector H = I - tau * [1, v1, v2]^T * [1, v1, v2] */
static void householder_small(int len, double* v, double& tau) {
    double xnorm = (len == 3) ? hypot_safe(v[1], v[2]) : dabs(v[1]);
    if (xnorm == 0.0) {
        tau = 0.0;
        return;
    }
    double alpha = v[0];
    double beta = -dsign(hypot_safe(alpha, xnorm), alpha);
    tau = (beta - alpha) / beta;
    double inv = 1.0 / (alpha - beta);
    v[0] = 1.0;
    v[1] *= inv;
    if (len == 3) v[2] *= inv;
}

void francis_double_shift_qr(
    DenseMatrix& T,
    DenseMatrix& Z,
    int ilo,
    int ihi,
    SchurStats& stats
) {
    int n = T.n;
    stats = SchurStats{};
    if (ilo >= ihi) return;

    const double smlnum = kSafeMin * (static_cast<double>(n) / kEps);
    constexpr double kDat1 = 0.75;
    constexpr double kDat2 = -0.4375;

    int i = ihi;
    int max_iters = 40 * (ihi - ilo + 1);
    int iter_total = 0;

    while (i >= ilo) {
        int l = ilo;
        int its = 0;
        bool deflated = false;

        for (; its <= 60; ++its) {
            /* 1. Search backwards for single small subdiagonal element (deflation) */
            int k = i;
            for (; k > l; --k) {
                if (dabs(T(k, k - 1)) <= smlnum) break;
                double tst = dabs(T(k - 1, k - 1)) + dabs(T(k, k));
                if (tst == 0.0) {
                    if (k - 2 >= ilo) tst += dabs(T(k - 1, k - 2));
                    if (k + 1 <= ihi) tst += dabs(T(k + 1, k));
                }
                double hkk1 = dabs(T(k, k - 1));
                if (hkk1 <= dmax(kEps * tst, smlnum)) {
                    double ab = dmax(hkk1, dabs(T(k - 1, k)));
                    double ba = dmin(hkk1, dabs(T(k - 1, k)));
                    double aa = dmax(dabs(T(k, k)), dabs(T(k - 1, k - 1) - T(k, k)));
                    double bb = dmin(dabs(T(k, k)), dabs(T(k - 1, k - 1) - T(k, k)));
                    double s = aa + ab;
                    if (ba * (ab / s) <= dmax(smlnum, kEps * (bb * (aa / s)))) {
                        break;
                    }
                }
            }
            l = k;
            if (l > ilo) {
                T(l, l - 1) = 0.0;
            }

            /* 2. Check for 1x1 or 2x2 converged block at bottom of active window */
            if (l >= i - 1) {
                if (l == i) {
                    stats.deflations_1x1++;
                } else {
                    /* 2x2 block at (i-1, i): standardize via DLANV2 */
                    double a = T(i - 1, i - 1);
                    double b = T(i - 1, i);
                    double c = T(i, i - 1);
                    double d = T(i, i);
                    double rt1r, rt1i, rt2r, rt2i, cs, sn;
                    dlanv2_standardize(a, b, c, d, rt1r, rt1i, rt2r, rt2i, cs, sn);
                    T(i - 1, i - 1) = a;
                    T(i - 1, i)     = b;
                    T(i, i - 1)     = c;
                    T(i, i)         = d;
                    apply_givens_similarity(T, Z, i - 1, cs, sn);
                    stats.deflations_2x2++;
                }
                i = l - 1;
                deflated = true;
                break;
            }

            if (iter_total >= max_iters) {
                stats.converged = false;
                return;
            }
            iter_total++;
            stats.total_iters++;

            /* 3. Choose implicit double shift (Wilkinson / Francis or exceptional shift) */
            double h11, h12, h21, h22;
            if (its == 10 || its == 20 || its == 35) {
                double s = dabs(T(i, i - 1)) + dabs(T(i - 1, i - 2));
                h11 = kDat1 * s + T(i, i);
                h12 = kDat2 * s;
                h21 = s;
                h22 = h11;
                stats.exceptional_shifts++;
            } else {
                h11 = T(i - 1, i - 1);
                h21 = T(i, i - 1);
                h12 = T(i - 1, i);
                h22 = T(i, i);
            }

            /* Compute eigenvalues (rt1, rt2) of 2x2 shift block without overflow */
            double rt1r, rt1i, rt2r, rt2i;
            double s = dabs(h11) + dabs(h12) + dabs(h21) + dabs(h22);
            if (s == 0.0) {
                rt1r = rt1i = rt2r = rt2i = 0.0;
            } else {
                h11 /= s; h12 /= s; h21 /= s; h22 /= s;
                double tr = 0.5 * (h11 + h22);
                double det = (h11 - tr) * (h22 - tr) - h12 * h21;
                double rtdisc = sqrt(dabs(det));
                if (det >= 0.0) {
                    rt1r = tr * s;
                    rt2r = rt1r;
                    rt1i = rtdisc * s;
                    rt2i = -rt1i;
                } else {
                    rt1r = tr + rtdisc;
                    rt2r = tr - rtdisc;
                    if (dabs(rt1r - h22) <= dabs(rt2r - h22)) {
                        rt1r *= s;
                        rt2r = rt1r;
                    } else {
                        rt2r *= s;
                        rt1r = rt2r;
                    }
                    rt1i = rt2i = 0.0;
                }
            }

            /* 4. Search backwards for tight bulge starting row m in [l..i-2] */
            double v[3] = {0.0, 0.0, 0.0};
            int m = i - 2;
            for (; m >= l; --m) {
                double h21s = T(m + 1, m);
                double sc = dabs(T(m, m) - rt2r) + dabs(rt2i) + dabs(h21s);
                h21s /= sc;
                v[0] = h21s * T(m, m + 1) + (T(m, m) - rt1r) * ((T(m, m) - rt2r) / sc) - rt1i * (rt2i / sc);
                v[1] = h21s * (T(m, m) + T(m + 1, m + 1) - rt1r - rt2r);
                v[2] = h21s * T(m + 2, m + 1);
                sc = dabs(v[0]) + dabs(v[1]) + dabs(v[2]);
                v[0] /= sc; v[1] /= sc; v[2] /= sc;
                if (m == l) break;
                if (dabs(T(m, m - 1)) * (dabs(v[1]) + dabs(v[2])) <=
                    kEps * dabs(v[0]) * (dabs(T(m - 1, m - 1)) + dabs(T(m, m)) + dabs(T(m + 1, m + 1)))) {
                    break;
                }
            }

            /* 5. Implicit double-shift bulge chasing across k = m .. i-1 */
            for (int k = m; k <= i - 1; ++k) {
                int nr = (i - k + 1 < 3) ? (i - k + 1) : 3;
                if (k > m) {
                    v[0] = T(k, k - 1);
                    v[1] = T(k + 1, k - 1);
                    if (nr == 3) v[2] = T(k + 2, k - 1);
                }

                double tau = 0.0;
                double v0_orig = v[0];
                double beta_norm = (nr == 3)
                    ? hypot_safe(v[0], hypot_safe(v[1], v[2]))
                    : hypot_safe(v[0], v[1]);
                double beta = (beta_norm == 0.0) ? 0.0 : -dsign(beta_norm, v0_orig);
                householder_small(nr, v, tau);

                if (k > m) {
                    T(k, k - 1) = beta;
                    T(k + 1, k - 1) = 0.0;
                    if (nr == 3) T(k + 2, k - 1) = 0.0;
                } else if (m > l) {
                    T(k, k - 1) *= (1.0 - tau);
                }

                if (tau == 0.0) continue;
                stats.bulge_steps++;

                double v1 = v[1];
                double t1 = tau * v1;
                if (nr == 3) {
                    double v2 = v[2];
                    double t2 = tau * v2;

                    /* Apply 3x3 reflector from the left to rows k..k+2, cols k..n-1 */
                    for (int j = k; j < n; ++j) {
                        double sum = T(k, j) + v1 * T(k + 1, j) + v2 * T(k + 2, j);
                        T(k, j)     -= sum * tau;
                        T(k + 1, j) -= sum * t1;
                        T(k + 2, j) -= sum * t2;
                    }
                    /* Apply 3x3 reflector from the right to rows 0..min(k+3, i), cols k..k+2 */
                    int rmax = (k + 3 < i) ? (k + 3) : i;
                    for (int r = 0; r <= rmax; ++r) {
                        double sum = T(r, k) + v1 * T(r, k + 1) + v2 * T(r, k + 2);
                        T(r, k)     -= sum * tau;
                        T(r, k + 1) -= sum * t1;
                        T(r, k + 2) -= sum * t2;
                    }
                    /* Accumulate into Schur vectors Z(:, k..k+2) */
                    for (int r = 0; r < n; ++r) {
                        double sum = Z(r, k) + v1 * Z(r, k + 1) + v2 * Z(r, k + 2);
                        Z(r, k)     -= sum * tau;
                        Z(r, k + 1) -= sum * t1;
                        Z(r, k + 2) -= sum * t2;
                    }
                } else {
                    /* Apply 2x2 reflector from the left to rows k..k+1, cols k..n-1 */
                    for (int j = k; j < n; ++j) {
                        double sum = T(k, j) + v1 * T(k + 1, j);
                        T(k, j)     -= sum * tau;
                        T(k + 1, j) -= sum * t1;
                    }
                    /* Apply 2x2 reflector from the right to rows 0..i, cols k..k+1 */
                    for (int r = 0; r <= i; ++r) {
                        double sum = T(r, k) + v1 * T(r, k + 1);
                        T(r, k)     -= sum * tau;
                        T(r, k + 1) -= sum * t1;
                    }
                    /* Accumulate into Schur vectors Z(:, k..k+1) */
                    for (int r = 0; r < n; ++r) {
                        double sum = Z(r, k) + v1 * Z(r, k + 1);
                        Z(r, k)     -= sum * tau;
                        Z(r, k + 1) -= sum * t1;
                    }
                }
            }
        }

        if (!deflated) {
            stats.converged = false;
            return;
        }
    }
}

} /* namespace schur */
