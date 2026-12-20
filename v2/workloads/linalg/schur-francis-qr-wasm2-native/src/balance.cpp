#include "balance.hpp"

namespace schur {

static void swap_row_col(DenseMatrix& A, int j, int m, int ilo, int ihi) {
    if (j == m) return;
    int n = A.n;
    /* Swap columns j and m for rows 0..ihi */
    for (int i = 0; i <= ihi; ++i) {
        double t = A(i, j);
        A(i, j) = A(i, m);
        A(i, m) = t;
    }
    /* Swap rows j and m for columns ilo..n-1 */
    for (int i = ilo; i < n; ++i) {
        double t = A(j, i);
        A(j, i) = A(m, i);
        A(m, i) = t;
    }
}

BalanceResult balance_matrix(DenseMatrix& A, bool do_permute, bool do_scale) {
    int n = A.n;
    BalanceResult res(n);
    int k = 0;
    int l = n - 1;

    if (do_permute) {
        /* Isolate eigenvalues at bottom-right (rows with zero off-diagonals in [0..l]) */
        bool found = true;
        while (found) {
            found = false;
            for (int j = l; j >= 0; --j) {
                bool isolated = true;
                for (int i = 0; i <= l; ++i) {
                    if (i != j && A(j, i) != 0.0) {
                        isolated = false;
                        break;
                    }
                }
                if (isolated) {
                    res.scale[l] = static_cast<double>(j);
                    if (j != l) {
                        swap_row_col(A, j, l, k, l);
                        res.n_perms++;
                    }
                    if (l == 0) {
                        res.ilo = 0;
                        res.ihi = 0;
                        return res;
                    }
                    l--;
                    found = true;
                    break;
                }
            }
        }

        /* Isolate eigenvalues at top-left (columns with zero off-diagonals in [k..l]) */
        found = true;
        while (found) {
            found = false;
            for (int j = k; j <= l; ++j) {
                bool isolated = true;
                for (int i = k; i <= l; ++i) {
                    if (i != j && A(i, j) != 0.0) {
                        isolated = false;
                        break;
                    }
                }
                if (isolated) {
                    res.scale[k] = static_cast<double>(j);
                    if (j != k) {
                        swap_row_col(A, j, k, k, l);
                        res.n_perms++;
                    }
                    k++;
                    found = true;
                    break;
                }
            }
        }
    }

    res.ilo = k;
    res.ihi = l;
    for (int i = k; i <= l; ++i) res.scale[i] = 1.0;

    if (!do_scale || k >= l) {
        return res;
    }

    /* Parlett-Reinsch power-of-2 diagonal similarity scaling (RADIX = 2.0) */
    constexpr double kRadix = 2.0;
    constexpr double kFactor = 0.95;
    constexpr double kSfMin1 = kSafeMin / kEps;
    constexpr double kSfMax1 = 1.0 / kSfMin1;
    constexpr double kSfMin2 = kSfMin1 * kRadix;
    constexpr double kSfMax2 = 1.0 / kSfMin2;

    bool noconv = true;
    int sweep = 0;
    while (noconv && sweep < 64) {
        noconv = false;
        sweep++;
        for (int i = k; i <= l; ++i) {
            double c = 0.0;
            double r = 0.0;
            double ca = 0.0;
            double ra = 0.0;
            for (int j = k; j <= l; ++j) {
                if (j == i) continue;
                double aji = dabs(A(j, i));
                double aij = dabs(A(i, j));
                c += aji;
                r += aij;
                if (aji > ca) ca = aji;
                if (aij > ra) ra = aij;
            }
            if (c == 0.0 || r == 0.0) continue;

            double g = r / kRadix;
            double f = 1.0;
            double s = c + r;
            while (c < g && dmax(f, dmax(c, ca)) < kSfMax2 && dmin(r, dmin(g, ra)) > kSfMin2) {
                f *= kRadix;
                c *= kRadix;
                ca *= kRadix;
                r /= kRadix;
                g /= kRadix;
                ra /= kRadix;
            }
            g = c / kRadix;
            while (g >= r && dmax(r, ra) < kSfMax2 && dmin(f, dmin(c, dmin(g, ca))) > kSfMin2) {
                f /= kRadix;
                c /= kRadix;
                g /= kRadix;
                ca /= kRadix;
                r *= kRadix;
                ra *= kRadix;
            }
            if ((c + r) >= kFactor * s) continue;
            if (f < 1.0 && res.scale[i] < 1.0 && f * res.scale[i] <= kSfMin1) continue;
            if (f > 1.0 && res.scale[i] > 1.0 && res.scale[i] >= kSfMax1 / f) continue;

            double inv_f = 1.0 / f;
            res.scale[i] *= f;
            noconv = true;
            res.n_scales++;

            for (int j = k; j < n; ++j) A(i, j) *= inv_f;
            for (int j = 0; j <= l; ++j) A(j, i) *= f;
        }
    }

    return res;
}

void backtransform_vectors(const BalanceResult& bal, bool scaled, DenseMatrix& Z) {
    int n = bal.n;
    if (scaled && bal.ilo <= bal.ihi) {
        for (int i = bal.ilo; i <= bal.ihi; ++i) {
            double s = bal.scale[i];
            if (s != 1.0) {
                for (int j = 0; j < n; ++j) Z(i, j) *= s;
            }
        }
    }
    /* Undo left permutations (ilo - 1 down to 0) */
    for (int i = bal.ilo - 1; i >= 0; --i) {
        int k = static_cast<int>(bal.scale[i]);
        if (k != i) {
            for (int j = 0; j < n; ++j) {
                double t = Z(i, j);
                Z(i, j) = Z(k, j);
                Z(k, j) = t;
            }
        }
    }
    /* Undo right permutations (ihi + 1 up to n - 1) */
    for (int i = bal.ihi + 1; i < n; ++i) {
        int k = static_cast<int>(bal.scale[i]);
        if (k != i) {
            for (int j = 0; j < n; ++j) {
                double t = Z(i, j);
                Z(i, j) = Z(k, j);
                Z(k, j) = t;
            }
        }
    }
}

} /* namespace schur */
