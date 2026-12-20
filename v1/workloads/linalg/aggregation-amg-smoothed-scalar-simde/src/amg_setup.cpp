#include "amg_types.hpp"

#include <math.h>
#include <stdlib.h>

namespace glorp_amg {

namespace {

static inline double fabs_d(double x) { return x < 0.0 ? -x : x; }

static void sort_csr_row(int32_t *cols, double *vals, int32_t count) {
    for (int32_t i = 1; i < count; ++i) {
        int32_t kc = cols[i];
        double kv = vals[i];
        int32_t j = i - 1;
        while (j >= 0 && cols[j] > kc) {
            cols[j + 1] = cols[j];
            vals[j + 1] = vals[j];
            --j;
        }
        cols[j + 1] = kc;
        vals[j + 1] = kv;
    }
}

static CsrMatrix csr_transpose(const CsrMatrix &M) {
    CsrMatrix T;
    T.n_rows = M.n_cols;
    T.n_cols = M.n_rows;
    T.nnz = M.nnz;
    T.row_ptr.alloc(static_cast<size_t>(T.n_rows) + 1);
    T.col_idx.alloc_uninit(static_cast<size_t>(T.nnz));
    T.val.alloc_uninit(static_cast<size_t>(T.nnz));

    for (int32_t k = 0; k < M.nnz; ++k) {
        T.row_ptr[M.col_idx[k] + 1]++;
    }
    for (int32_t r = 0; r < T.n_rows; ++r) {
        T.row_ptr[r + 1] += T.row_ptr[r];
    }

    Buf<int32_t> next(static_cast<size_t>(T.n_rows));
    memcpy(next.data(), T.row_ptr.data(), static_cast<size_t>(T.n_rows) * sizeof(int32_t));

    for (int32_t r = 0; r < M.n_rows; ++r) {
        int32_t start = M.row_ptr[r];
        int32_t end = M.row_ptr[r + 1];
        for (int32_t k = start; k < end; ++k) {
            int32_t c = M.col_idx[k];
            int32_t dst = next[c]++;
            T.col_idx[dst] = r;
            T.val[dst] = M.val[k];
        }
    }
    return T;
}

static CsrMatrix spgemm_csr(const CsrMatrix &A, const CsrMatrix &B, double drop_tol) {
    CsrMatrix C;
    C.n_rows = A.n_rows;
    C.n_cols = B.n_cols;
    C.row_ptr.alloc(static_cast<size_t>(C.n_rows) + 1);

    Buf<int32_t> marker(static_cast<size_t>(C.n_cols));
    for (int32_t j = 0; j < C.n_cols; ++j) marker[j] = -1;

    // Pass 1: symbolic count of nonzeros per row
    int32_t total_nnz = 0;
    for (int32_t i = 0; i < A.n_rows; ++i) {
        int32_t row_nnz = 0;
        int32_t a_start = A.row_ptr[i];
        int32_t a_end = A.row_ptr[i + 1];
        for (int32_t ka = a_start; ka < a_end; ++ka) {
            int32_t k = A.col_idx[ka];
            int32_t b_start = B.row_ptr[k];
            int32_t b_end = B.row_ptr[k + 1];
            for (int32_t kb = b_start; kb < b_end; ++kb) {
                int32_t j = B.col_idx[kb];
                if (marker[j] != i) {
                    marker[j] = i;
                    ++row_nnz;
                }
            }
        }
        total_nnz += row_nnz;
        C.row_ptr[i + 1] = total_nnz;
    }

    Buf<int32_t> raw_cols(static_cast<size_t>(total_nnz));
    Buf<double> raw_vals(static_cast<size_t>(total_nnz));
    Buf<double> acc(static_cast<size_t>(C.n_cols));
    for (int32_t j = 0; j < C.n_cols; ++j) marker[j] = -1;

    // Pass 2: numeric accumulation
    Buf<int32_t> final_row_ptr(static_cast<size_t>(C.n_rows) + 1);
    int32_t write_pos = 0;
    for (int32_t i = 0; i < A.n_rows; ++i) {
        int32_t count = 0;
        int32_t base = C.row_ptr[i];
        int32_t a_start = A.row_ptr[i];
        int32_t a_end = A.row_ptr[i + 1];
        for (int32_t ka = a_start; ka < a_end; ++ka) {
            int32_t k = A.col_idx[ka];
            double aik = A.val[ka];
            int32_t b_start = B.row_ptr[k];
            int32_t b_end = B.row_ptr[k + 1];
            for (int32_t kb = b_start; kb < b_end; ++kb) {
                int32_t j = B.col_idx[kb];
                double prod = aik * B.val[kb];
                if (marker[j] != i) {
                    marker[j] = i;
                    acc[j] = prod;
                    raw_cols[base + count] = j;
                    ++count;
                } else {
                    acc[j] += prod;
                }
            }
        }

        double row_max = 0.0;
        for (int32_t t = 0; t < count; ++t) {
            double v = acc[raw_cols[base + t]];
            raw_vals[base + t] = v;
            double av = fabs_d(v);
            if (av > row_max) row_max = av;
        }

        int32_t kept = 0;
        double thresh = drop_tol * row_max;
        for (int32_t t = 0; t < count; ++t) {
            int32_t col = raw_cols[base + t];
            double v = raw_vals[base + t];
            if (fabs_d(v) > thresh || col == i) {
                raw_cols[write_pos + kept] = col;
                raw_vals[write_pos + kept] = v;
                ++kept;
            }
        }
        sort_csr_row(raw_cols.data() + write_pos, raw_vals.data() + write_pos, kept);
        write_pos += kept;
        final_row_ptr[i + 1] = write_pos;
    }

    C.nnz = write_pos;
    C.row_ptr = static_cast<Buf<int32_t> &&>(final_row_ptr);
    C.col_idx.alloc_uninit(static_cast<size_t>(write_pos));
    C.val.alloc_uninit(static_cast<size_t>(write_pos));
    if (write_pos > 0) {
        memcpy(C.col_idx.data(), raw_cols.data(), static_cast<size_t>(write_pos) * sizeof(int32_t));
        memcpy(C.val.data(), raw_vals.data(), static_cast<size_t>(write_pos) * sizeof(double));
    }
    return C;
}

static double estimate_spectral_radius(const CsrMatrix &Af, const double *df_diag) {
    const int32_t n = Af.n_rows;
    if (n <= 0) return 1.0;

    // Gershgorin upper bound on D_f^-1 A_f
    double gersh = 0.0;
    for (int32_t i = 0; i < n; ++i) {
        double row_sum = 0.0;
        for (int32_t k = Af.row_ptr[i]; k < Af.row_ptr[i + 1]; ++k) {
            row_sum += fabs_d(Af.val[k]);
        }
        double bound = row_sum / df_diag[i];
        if (bound > gersh) gersh = bound;
    }

    // Power / Rayleigh iteration on D_f^-1 A_f
    Buf<double> v(static_cast<size_t>(n));
    Buf<double> w(static_cast<size_t>(n));
    for (int32_t i = 0; i < n; ++i) {
        double sign = (i & 1) ? -1.0 : 1.0;
        v[i] = sign * (1.0 + 0.15 * sin(0.31 * static_cast<double>(i + 1)));
    }
    double norm0 = sqrt(vec_dot_simd(v.data(), v.data(), n));
    if (norm0 > 0.0) {
        double inv = 1.0 / norm0;
        for (int32_t i = 0; i < n; ++i) v[i] *= inv;
    }

    double rho = gersh;
    for (int iter = 0; iter < 14; ++iter) {
        csr_matvec_simd(Af, v.data(), w.data());
        for (int32_t i = 0; i < n; ++i) {
            w[i] /= df_diag[i];
        }
        double rayleigh = fabs_d(vec_dot_simd(v.data(), w.data(), n));
        double wn = sqrt(vec_dot_simd(w.data(), w.data(), n));
        if (wn < 1e-14) break;
        double inv_w = 1.0 / wn;
        for (int32_t i = 0; i < n; ++i) v[i] = w[i] * inv_w;
        rho = wn > rayleigh ? wn : rayleigh;
    }

    if (rho < 1.0) rho = 1.0;
    if (rho > gersh && gersh > 0.0) rho = gersh;
    return rho;
}

static bool factor_dense_cholesky(const CsrMatrix &A, Buf<double> &L) {
    const int32_t n = A.n_rows;
    L.alloc(static_cast<size_t>(n) * static_cast<size_t>(n));
    for (int32_t i = 0; i < n; ++i) {
        for (int32_t k = A.row_ptr[i]; k < A.row_ptr[i + 1]; ++k) {
            int32_t j = A.col_idx[k];
            if (j <= i) {
                L[static_cast<size_t>(i) * n + j] = A.val[k];
            }
        }
    }

    for (int32_t j = 0; j < n; ++j) {
        double diag = L[static_cast<size_t>(j) * n + j];
        for (int32_t k = 0; k < j; ++k) {
            double ljk = L[static_cast<size_t>(j) * n + k];
            diag -= ljk * ljk;
        }
        if (diag <= 1e-14) {
            diag = 1e-14;
        }
        double ljj = sqrt(diag);
        L[static_cast<size_t>(j) * n + j] = ljj;
        double inv_ljj = 1.0 / ljj;

        for (int32_t i = j + 1; i < n; ++i) {
            double s = L[static_cast<size_t>(i) * n + j];
            const double *row_i = L.data() + static_cast<size_t>(i) * n;
            const double *row_j = L.data() + static_cast<size_t>(j) * n;
            if (j >= 2) {
                s -= vec_dot_simd(row_i, row_j, j);
            } else {
                for (int32_t k = 0; k < j; ++k) {
                    s -= row_i[k] * row_j[k];
                }
            }
            L[static_cast<size_t>(i) * n + j] = s * inv_ljj;
        }
    }
    return true;
}

} // namespace

void CsrMatrix::extract_diag() {
    diag.alloc(static_cast<size_t>(n_rows));
    for (int32_t i = 0; i < n_rows; ++i) {
        double d = 0.0;
        for (int32_t k = row_ptr[i]; k < row_ptr[i + 1]; ++k) {
            if (col_idx[k] == i) {
                d = val[k];
                break;
            }
        }
        diag[i] = (d > 1e-15) ? d : 1.0;
    }
}

void assemble_anisotropic_q1_fem(CsrMatrix &A, Buf<double> &rhs, int32_t nx, int32_t ny,
                                 double eps, double angle_rad, double reaction) {
    // Interior nodes: (nx - 1) x (ny - 1) with homogeneous Dirichlet BC on boundary
    const int32_t ix_n = nx - 1;
    const int32_t iy_n = ny - 1;
    const int32_t n = ix_n * iy_n;

    const double hx = 1.0 / static_cast<double>(nx);
    const double hy = 1.0 / static_cast<double>(ny);
    const double c = cos(angle_rad);
    const double s = sin(angle_rad);

    // Rotated diffusion tensor K = Q * diag(1, eps) * Q^T
    const double kxx_base = c * c + eps * s * s;
    const double kyy_base = s * s + eps * c * c;
    const double kxy_base = (1.0 - eps) * c * s;

    // 2x2 Gauss points on reference square [-1, 1]^2
    const double gp[2] = { -0.57735026918962576451, 0.57735026918962576451 };

    // Pre-allocate up to 9 entries per row
    Buf<int32_t> row_ptr(static_cast<size_t>(n) + 1);
    Buf<int32_t> col_idx(static_cast<size_t>(n) * 9);
    Buf<double> val(static_cast<size_t>(n) * 9);
    rhs.alloc(static_cast<size_t>(n));

    int32_t nnz = 0;
    for (int32_t gy = 0; gy < iy_n; ++gy) {
        for (int32_t gx = 0; gx < ix_n; ++gx) {
            const int32_t row = gy * ix_n + gx;
            row_ptr[row] = nnz;
            for (int32_t dy = -1; dy <= 1; ++dy) {
                int32_t ny_idx = gy + dy;
                if (ny_idx < 0 || ny_idx >= iy_n) continue;
                for (int32_t dx = -1; dx <= 1; ++dx) {
                    int32_t nx_idx = gx + dx;
                    if (nx_idx < 0 || nx_idx >= ix_n) continue;
                    col_idx[nnz] = ny_idx * ix_n + nx_idx;
                    val[nnz] = 0.0;
                    ++nnz;
                }
            }
        }
    }
    row_ptr[n] = nnz;

    auto add_entry = [&](int32_t r, int32_t c_idx, double v) {
        for (int32_t k = row_ptr[r]; k < row_ptr[r + 1]; ++k) {
            if (col_idx[k] == c_idx) {
                val[k] += v;
                return;
            }
        }
    };

    const double detJ = 0.25 * hx * hy;

    // Element-by-element Q1 assembly
    for (int32_t ey = 0; ey < ny; ++ey) {
        for (int32_t ex = 0; ex < nx; ++ex) {
            // Node global interior indices (-1 if boundary)
            int32_t gnodes[4];
            int32_t nxs[4] = { ex - 1, ex, ex, ex - 1 };
            int32_t nys[4] = { ey - 1, ey - 1, ey, ey };
            for (int a = 0; a < 4; ++a) {
                if (nxs[a] >= 0 && nxs[a] < ix_n && nys[a] >= 0 && nys[a] < iy_n) {
                    gnodes[a] = nys[a] * ix_n + nxs[a];
                } else {
                    gnodes[a] = -1;
                }
            }

            double ke[4][4] = {};
            double fe[4] = {};

            for (int qy = 0; qy < 2; ++qy) {
                double eta = gp[qy];
                for (int qx = 0; qx < 2; ++qx) {
                    double xi = gp[qx];
                    double x = (static_cast<double>(ex) + 0.5 * (1.0 + xi)) * hx;
                    double y = (static_cast<double>(ey) + 0.5 * (1.0 + eta)) * hy;

                    double mod = 1.0 + 0.45 * sin(6.283185307179586 * x) * cos(6.283185307179586 * y);
                    double kxx = mod * kxx_base;
                    double kyy = mod * kyy_base;
                    double kxy = mod * kxy_base;

                    double phi[4] = {
                        0.25 * (1.0 - xi) * (1.0 - eta),
                        0.25 * (1.0 + xi) * (1.0 - eta),
                        0.25 * (1.0 + xi) * (1.0 + eta),
                        0.25 * (1.0 - xi) * (1.0 + eta)
                    };
                    double dphi_dx[4] = {
                        -0.5 * (1.0 - eta) / hx,
                         0.5 * (1.0 - eta) / hx,
                         0.5 * (1.0 + eta) / hx,
                        -0.5 * (1.0 + eta) / hx
                    };
                    double dphi_dy[4] = {
                        -0.5 * (1.0 - xi) / hy,
                        -0.5 * (1.0 + xi) / hy,
                         0.5 * (1.0 + xi) / hy,
                         0.5 * (1.0 - xi) / hy
                    };

                    double f_xy = sin(3.141592653589793 * x) * sin(6.283185307179586 * y)
                                + 0.5 * cos(9.42477796076938 * x) * sin(3.141592653589793 * y);

                    for (int a = 0; a < 4; ++a) {
                        fe[a] += phi[a] * f_xy * detJ;
                        for (int b = 0; b < 4; ++b) {
                            double grad_term = dphi_dx[a] * (kxx * dphi_dx[b] + kxy * dphi_dy[b])
                                             + dphi_dy[a] * (kxy * dphi_dx[b] + kyy * dphi_dy[b]);
                            double mass_term = reaction * phi[a] * phi[b];
                            ke[a][b] += (grad_term + mass_term) * detJ;
                        }
                    }
                }
            }

            for (int a = 0; a < 4; ++a) {
                int32_t ga = gnodes[a];
                if (ga < 0) continue;
                rhs[ga] += fe[a];
                for (int b = 0; b < 4; ++b) {
                    int32_t gb = gnodes[b];
                    if (gb < 0) continue;
                    add_entry(ga, gb, ke[a][b]);
                }
            }
        }
    }

    A.n_rows = n;
    A.n_cols = n;
    A.nnz = nnz;
    A.row_ptr = static_cast<Buf<int32_t> &&>(row_ptr);
    A.col_idx.alloc_uninit(static_cast<size_t>(nnz));
    A.val.alloc_uninit(static_cast<size_t>(nnz));
    memcpy(A.col_idx.data(), col_idx.data(), static_cast<size_t>(nnz) * sizeof(int32_t));
    memcpy(A.val.data(), val.data(), static_cast<size_t>(nnz) * sizeof(double));
    A.extract_diag();
}

void build_amg_hierarchy(AmgHierarchy &H, CsrMatrix &&fine_A, double theta_soc, int32_t max_coarse_n) {
    H.num_levels = 0;
    H.coarse_ok = false;
    H.coarse_n = 0;
    H.coarse_chol.reset();

    CsrMatrix cur_A = static_cast<CsrMatrix &&>(fine_A);
    Buf<double> nullspace(static_cast<size_t>(cur_A.n_rows));
    for (int32_t i = 0; i < cur_A.n_rows; ++i) nullspace[i] = 1.0;

    for (int32_t lvl = 0; lvl < MAX_AMG_LEVELS; ++lvl) {
        AmgLevel &L = H.levels[lvl];
        L.A = static_cast<CsrMatrix &&>(cur_A);
        L.A.extract_diag();
        const int32_t n = L.A.n_rows;
        L.work_x.alloc(static_cast<size_t>(n));
        L.work_b.alloc(static_cast<size_t>(n));
        L.work_r.alloc(static_cast<size_t>(n));
        L.smoother_omega = 0.67;
        L.n_aggs = 0;

        H.num_levels = lvl + 1;
        if (n <= max_coarse_n || lvl == MAX_AMG_LEVELS - 1) {
            H.coarse_n = n;
            H.coarse_ok = factor_dense_cholesky(L.A, H.coarse_chol);
            break;
        }

        // 1. Build strength-of-connection mask & filtered matrix A_f
        Buf<uint8_t> is_strong(static_cast<size_t>(L.A.nnz));
        Buf<double> af_diag(static_cast<size_t>(n));
        CsrMatrix Af;
        Af.n_rows = n;
        Af.n_cols = n;
        Af.row_ptr.alloc(static_cast<size_t>(n) + 1);

        int32_t af_nnz = 0;
        for (int32_t i = 0; i < n; ++i) {
            double dii = L.A.diag[i];
            double diag_lump = 0.0;
            int32_t strong_cnt = 0;
            for (int32_t k = L.A.row_ptr[i]; k < L.A.row_ptr[i + 1]; ++k) {
                int32_t j = L.A.col_idx[k];
                double aij = L.A.val[k];
                if (j == i) {
                    is_strong[k] = 1;
                    diag_lump += aij;
                    ++strong_cnt;
                } else {
                    double djj = L.A.diag[j];
                    double thresh = theta_soc * sqrt(dii * djj);
                    if (fabs_d(aij) >= thresh) {
                        is_strong[k] = 1;
                        ++strong_cnt;
                    } else {
                        is_strong[k] = 0;
                        diag_lump += aij;
                    }
                }
            }
            if (diag_lump < 0.5 * dii) diag_lump = 0.5 * dii;
            af_diag[i] = diag_lump;
            af_nnz += strong_cnt;
            Af.row_ptr[i + 1] = af_nnz;
        }

        Af.nnz = af_nnz;
        Af.col_idx.alloc_uninit(static_cast<size_t>(af_nnz));
        Af.val.alloc_uninit(static_cast<size_t>(af_nnz));
        int32_t ap = 0;
        for (int32_t i = 0; i < n; ++i) {
            for (int32_t k = L.A.row_ptr[i]; k < L.A.row_ptr[i + 1]; ++k) {
                if (is_strong[k]) {
                    int32_t j = L.A.col_idx[k];
                    Af.col_idx[ap] = j;
                    Af.val[ap] = (j == i) ? af_diag[i] : L.A.val[k];
                    ++ap;
                }
            }
        }

        // 2. Two-pass greedy heavy-edge aggregation on strong graph
        Buf<int32_t> agg(static_cast<size_t>(n));
        for (int32_t i = 0; i < n; ++i) agg[i] = -1;
        int32_t n_aggs = 0;

        // Pass 1: root nodes whose strong neighbors are all unaggregated
        for (int32_t i = 0; i < n; ++i) {
            if (agg[i] >= 0) continue;
            bool all_free = true;
            int32_t strong_nbrs = 0;
            for (int32_t k = Af.row_ptr[i]; k < Af.row_ptr[i + 1]; ++k) {
                int32_t j = Af.col_idx[k];
                if (j == i) continue;
                ++strong_nbrs;
                if (agg[j] >= 0) {
                    all_free = false;
                    break;
                }
            }
            if (all_free && strong_nbrs > 0) {
                int32_t cid = n_aggs++;
                agg[i] = cid;
                for (int32_t k = Af.row_ptr[i]; k < Af.row_ptr[i + 1]; ++k) {
                    int32_t j = Af.col_idx[k];
                    if (j != i) agg[j] = cid;
                }
            }
        }

        // Pass 2: assign remaining unaggregated nodes to strongest neighboring aggregate
        Buf<int32_t> cand_agg(64);
        Buf<double> cand_wt(64);
        for (int32_t i = 0; i < n; ++i) {
            if (agg[i] >= 0) continue;
            int32_t nc = 0;
            double dii = L.A.diag[i];
            for (int32_t k = Af.row_ptr[i]; k < Af.row_ptr[i + 1]; ++k) {
                int32_t j = Af.col_idx[k];
                if (j == i || agg[j] < 0) continue;
                int32_t cid = agg[j];
                double w = fabs_d(Af.val[k]) / sqrt(dii * L.A.diag[j]);
                int32_t found = -1;
                for (int32_t c = 0; c < nc; ++c) {
                    if (cand_agg[c] == cid) {
                        found = c;
                        break;
                    }
                }
                if (found >= 0) {
                    cand_wt[found] += w;
                } else if (nc < 64) {
                    cand_agg[nc] = cid;
                    cand_wt[nc] = w;
                    ++nc;
                }
            }
            if (nc > 0) {
                int32_t best = 0;
                for (int32_t c = 1; c < nc; ++c) {
                    if (cand_wt[c] > cand_wt[best]) best = c;
                }
                agg[i] = cand_agg[best];
            } else {
                // Isolated node or uncoupled cluster: aggregate with free strong neighbors or singleton
                int32_t cid = n_aggs++;
                agg[i] = cid;
                for (int32_t k = Af.row_ptr[i]; k < Af.row_ptr[i + 1]; ++k) {
                    int32_t j = Af.col_idx[k];
                    if (j != i && agg[j] < 0) agg[j] = cid;
                }
            }
        }

        if (n_aggs <= 0 || n_aggs >= (n * 85) / 100) {
            H.coarse_n = n;
            H.coarse_ok = factor_dense_cholesky(L.A, H.coarse_chol);
            break;
        }
        L.n_aggs = n_aggs;

        // 3. Tentative prolongator P0 and coarse nullspace B_c
        Buf<double> next_null(static_cast<size_t>(n_aggs));
        for (int32_t i = 0; i < n; ++i) {
            int32_t cid = agg[i];
            next_null[cid] += nullspace[i] * nullspace[i];
        }
        for (int32_t c = 0; c < n_aggs; ++c) {
            double s = sqrt(next_null[c]);
            next_null[c] = (s > 1e-15) ? s : 1.0;
        }

        Buf<double> p0_val(static_cast<size_t>(n));
        for (int32_t i = 0; i < n; ++i) {
            p0_val[i] = nullspace[i] / next_null[agg[i]];
        }

        // 4. Jacobi prolongator smoothing: P = (I - omega * D_f^-1 * A_f) * P0
        double rho = estimate_spectral_radius(Af, af_diag.data());
        double omega = 4.0 / (3.0 * rho);
        L.smoother_omega = omega;

        CsrMatrix P;
        P.n_rows = n;
        P.n_cols = n_aggs;
        P.row_ptr.alloc(static_cast<size_t>(n) + 1);

        Buf<int32_t> marker(static_cast<size_t>(n_aggs));
        for (int32_t c = 0; c < n_aggs; ++c) marker[c] = -1;

        int32_t p_est_nnz = 0;
        for (int32_t i = 0; i < n; ++i) {
            int32_t row_c = 0;
            int32_t self_c = agg[i];
            marker[self_c] = i;
            ++row_c;
            for (int32_t k = Af.row_ptr[i]; k < Af.row_ptr[i + 1]; ++k) {
                int32_t cj = agg[Af.col_idx[k]];
                if (marker[cj] != i) {
                    marker[cj] = i;
                    ++row_c;
                }
            }
            p_est_nnz += row_c;
            P.row_ptr[i + 1] = p_est_nnz;
        }

        P.nnz = p_est_nnz;
        P.col_idx.alloc_uninit(static_cast<size_t>(p_est_nnz));
        P.val.alloc_uninit(static_cast<size_t>(p_est_nnz));
        Buf<double> p_acc(static_cast<size_t>(n_aggs));
        for (int32_t c = 0; c < n_aggs; ++c) marker[c] = -1;

        for (int32_t i = 0; i < n; ++i) {
            int32_t base = P.row_ptr[i];
            int32_t cnt = 0;
            int32_t self_c = agg[i];
            marker[self_c] = i;
            p_acc[self_c] = p0_val[i];
            P.col_idx[base + cnt++] = self_c;

            double scale = -omega / af_diag[i];
            for (int32_t k = Af.row_ptr[i]; k < Af.row_ptr[i + 1]; ++k) {
                int32_t j = Af.col_idx[k];
                int32_t cj = agg[j];
                double contrib = scale * Af.val[k] * p0_val[j];
                if (marker[cj] != i) {
                    marker[cj] = i;
                    p_acc[cj] = contrib;
                    P.col_idx[base + cnt++] = cj;
                } else {
                    p_acc[cj] += contrib;
                }
            }
            for (int32_t t = 0; t < cnt; ++t) {
                P.val[base + t] = p_acc[P.col_idx[base + t]];
            }
            sort_csr_row(P.col_idx.data() + base, P.val.data() + base, cnt);
        }

        // 5. R = P^T and Galerkin coarse operator A_c = R * A * P
        CsrMatrix R = csr_transpose(P);
        CsrMatrix AP = spgemm_csr(L.A, P, 1e-15);
        CsrMatrix Ac = spgemm_csr(R, AP, 1e-14);

        L.P = static_cast<CsrMatrix &&>(P);
        L.R = static_cast<CsrMatrix &&>(R);
        cur_A = static_cast<CsrMatrix &&>(Ac);
        nullspace = static_cast<Buf<double> &&>(next_null);
    }
}

} // namespace glorp_amg
