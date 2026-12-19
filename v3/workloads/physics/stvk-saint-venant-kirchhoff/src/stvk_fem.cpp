#include "stvk.hpp"
#include "xxhash.h"
#include <wasm_simd128.h>

static int find_csr_block(const ShellMesh* m, int row, int col) {
    int lo = m->csr_row_ptr[row];
    int hi = m->csr_row_ptr[row + 1] - 1;
    while (lo <= hi) {
        int mid = (lo + hi) >> 1;
        int c = m->csr_col_idx[mid];
        if (c == col) return mid;
        if (c < col) lo = mid + 1;
        else hi = mid - 1;
    }
    return -1;
}

static inline double mat3_frob_norm(const Mat3& a) {
    double s = 0.0;
    for (int i = 0; i < 3; i++)
        for (int j = 0; j < 3; j++)
            s += a.m[i][j] * a.m[i][j];
    return sqrt(s);
}

static inline double mat3_ddot(const Mat3& a, const Mat3& b) {
    double s = 0.0;
    for (int i = 0; i < 3; i++)
        for (int j = 0; j < 3; j++)
            s += a.m[i][j] * b.m[i][j];
    return s;
}

/// Evaluates Saint Venant-Kirchhoff (StVK) internal nodal forces, quadratic
/// Green-Lagrange strain energy, and assembles exact 3x3 block tangent stiffness
/// into auxiliary Memory 1 ($stvk_mem).
static void assemble_stvk_system(
    const ShellMesh* m,
    const StvkMaterial& mat,
    double load_factor,
    Vec3* residual_out,
    double* total_energy_out,
    double* max_strain_out,
    bool assemble_tangent
) {
    int nn = m->num_nodes;
    for (int i = 0; i < nn; i++) {
        residual_out[i] = m->ext_force[i] * load_factor;
    }
    if (assemble_tangent) {
        stvk_mm_zero_blocks(m->csr_nnz);
    }

    double energy_sum = 0.0;
    double max_e = 0.0;
    double lambda = mat.lambda;
    double mu = mat.mu;
    double fk = mat.fiber_k;

    for (int e = 0; e < m->num_tets; e++) {
        const TetElement& el = m->tets[e];
        Vec3 x0 = m->pos[el.n[0]];
        Vec3 x1 = m->pos[el.n[1]];
        Vec3 x2 = m->pos[el.n[2]];
        Vec3 x3 = m->pos[el.n[3]];

        Vec3 d1 = x1 - x0;
        Vec3 d2 = x2 - x0;
        Vec3 d3 = x3 - x0;

        Mat3 ds{};
        ds.m[0][0] = d1.x; ds.m[0][1] = d2.x; ds.m[0][2] = d3.x;
        ds.m[1][0] = d1.y; ds.m[1][1] = d2.y; ds.m[1][2] = d3.y;
        ds.m[2][0] = d1.z; ds.m[2][1] = d2.z; ds.m[2][2] = d3.z;

        // Deformation gradient F = Ds * Dm_inv
        Mat3 F = ds.mul(el.dm_inv);
        Mat3 Ft = F.transpose();

        // Green-Lagrange strain E = 0.5 * (F^T * F - I)
        Mat3 E = (Ft.mul(F) - Mat3::identity()) * 0.5;
        double e_norm = mat3_frob_norm(E);
        if (e_norm > max_e) max_e = e_norm;

        double trE = E.trace();
        // Second Piola-Kirchhoff stress S = lambda*tr(E)*I + 2*mu*E (+ fiber anisotropy)
        Mat3 S = Mat3::identity() * (lambda * trE) + E * (2.0 * mu);

        Vec3 a0 = el.fiber_dir;
        double e_fib = a0.dot(E.mul_vec(a0));
        if (fk > 0.0) {
            for (int r = 0; r < 3; r++) {
                double ar = (r == 0) ? a0.x : ((r == 1) ? a0.y : a0.z);
                for (int c = 0; c < 3; c++) {
                    double ac = (c == 0) ? a0.x : ((c == 1) ? a0.y : a0.z);
                    S.m[r][c] += fk * e_fib * ar * ac;
                }
            }
        }

        // Quadratic StVK strain energy: W = V * (0.5*lambda*tr(E)^2 + mu*tr(E^2) + 0.5*fk*e_fib^2)
        double psi = 0.5 * lambda * trE * trE + mu * mat3_ddot(E, E) + 0.5 * fk * e_fib * e_fib;
        energy_sum += el.rest_vol * psi;

        // First Piola-Kirchhoff stress P = F * S
        Mat3 P = F.mul(S);
        // Nodal force matrix H = -V * P * Dm_inv^T  (columns 0,1,2 correspond to nodes 1,2,3)
        Mat3 dm_inv_t = el.dm_inv.transpose();
        Mat3 H = P.mul(dm_inv_t) * (-el.rest_vol);

        Vec3 f1 = {H.m[0][0], H.m[1][0], H.m[2][0]};
        Vec3 f2 = {H.m[0][1], H.m[1][1], H.m[2][1]};
        Vec3 f3 = {H.m[0][2], H.m[1][2], H.m[2][2]};
        Vec3 f0 = (f1 + f2 + f3) * (-1.0);

        residual_out[el.n[0]] = residual_out[el.n[0]] + f0;
        residual_out[el.n[1]] = residual_out[el.n[1]] + f1;
        residual_out[el.n[2]] = residual_out[el.n[2]] + f2;
        residual_out[el.n[3]] = residual_out[el.n[3]] + f3;

        if (assemble_tangent) {
            // Shape-function gradients g_a = Dm_inv^T col(a-1) for a=1..3, g_0 = -(g_1+g_2+g_3)
            Vec3 g[4];
            g[1] = {el.dm_inv.m[0][0], el.dm_inv.m[0][1], el.dm_inv.m[0][2]};
            g[2] = {el.dm_inv.m[1][0], el.dm_inv.m[1][1], el.dm_inv.m[1][2]};
            g[3] = {el.dm_inv.m[2][0], el.dm_inv.m[2][1], el.dm_inv.m[2][2]};
            g[0] = (g[1] + g[2] + g[3]) * (-1.0);

            // Compute exact 3x3 tangent blocks K_ab = -d(f_a)/d(x_b) = V * (geo + mat)
            for (int a = 0; a < 4; a++) {
                Vec3 ga = g[a];
                Vec3 s_ga = S.mul_vec(ga);
                Vec3 f_ga = F.mul_vec(ga);
                for (int b = 0; b < 4; b++) {
                    Vec3 gb = g[b];
                    Vec3 f_gb = F.mul_vec(gb);
                    // Geometric stiffness: (ga^T * S * gb) * I_3
                    double geo = ga.dot(S.mul_vec(gb));
                    // Material stiffness for StVK:
                    // lambda * (F*ga)(F*gb)^T + mu * ((F*gb)(F*ga)^T + (ga.gb)*(F*F^T))
                    double ga_gb = ga.dot(gb);
                    Mat3 fft = F.mul(Ft);

                    double k3x3[9];
                    for (int r = 0; r < 3; r++) {
                        double fga_r = (r == 0) ? f_ga.x : ((r == 1) ? f_ga.y : f_ga.z);
                        double fgb_r = (r == 0) ? f_gb.x : ((r == 1) ? f_gb.y : f_gb.z);
                        double ar = (r == 0) ? a0.x : ((r == 1) ? a0.y : a0.z);
                        for (int c = 0; c < 3; c++) {
                            double fgb_c = (c == 0) ? f_gb.x : ((c == 1) ? f_gb.y : f_gb.z);
                            double fga_c = (c == 0) ? f_ga.x : ((c == 1) ? f_ga.y : f_ga.z);
                            double ac = (c == 0) ? a0.x : ((c == 1) ? a0.y : a0.z);

                            double mat_val = lambda * fga_r * fgb_c +
                                             mu * (fgb_r * fga_c + ga_gb * fft.m[r][c]);
                            if (fk > 0.0) {
                                double fa_dot_a0 = F.mul_vec(a0).dot({r == 0 ? 1.0 : 0.0, r == 1 ? 1.0 : 0.0, r == 2 ? 1.0 : 0.0});
                                double fb_dot_a0 = F.mul_vec(a0).dot({c == 0 ? 1.0 : 0.0, c == 1 ? 1.0 : 0.0, c == 2 ? 1.0 : 0.0});
                                double ga_a = ga.dot(a0);
                                double gb_a = gb.dot(a0);
                                mat_val += fk * fa_dot_a0 * fb_dot_a0 * ga_a * gb_a;
                                (void)ar; (void)ac;
                            }
                            double v = el.rest_vol * (mat_val + ((r == c) ? geo : 0.0));
                            // Mild Levenberg-Marquardt diagonal damping under compressive buckling
                            if (a == b && r == c) v += el.rest_vol * 0.05 * mu;
                            k3x3[r * 3 + c] = v;
                        }
                    }
                    (void)s_ga;
                    int blk = find_csr_block(m, m->tets[e].n[a], m->tets[e].n[b]);
                    if (blk >= 0) {
                        stvk_mm_add_block(blk, k3x3);
                    }
                }
            }
        }
    }

    for (int i = 0; i < nn; i++) {
        if (m->fixed[i]) residual_out[i] = {0.0, 0.0, 0.0};
    }
    *total_energy_out = energy_sum;
    *max_strain_out = max_e;
}

/// Relaxed-SIMD dot product of two 3*nn double vectors using wasm_i64x2_relaxed_laneselect
/// to mask Dirichlet-clamped nodes cleanly without branch misprediction.
static double relaxed_dot_free(const double* a, const double* b, const uint8_t* fixed, int nn) {
    v128_t acc = wasm_f64x2_splat(0.0);
    v128_t vzero = wasm_f64x2_splat(0.0);
    double tail_acc = 0.0;

    for (int i = 0; i < nn; i++) {
        int64_t m64 = fixed[i] ? 0LL : -1LL;
        v128_t mask = wasm_i64x2_splat(m64);
        const double* pa = &a[i * 3];
        const double* pb = &b[i * 3];
        v128_t va01 = wasm_i64x2_relaxed_laneselect(wasm_v128_load(pa), vzero, mask);
        v128_t vb01 = wasm_i64x2_relaxed_laneselect(wasm_v128_load(pb), vzero, mask);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(va01, vb01));
        if (!fixed[i]) {
            tail_acc += pa[2] * pb[2];
        }
    }
    return wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1) + tail_acc;
}

static void solve_pcg_block_jacobi(
    const ShellMesh* m,
    const double* rhs,
    double* dx,
    double* z_buf,
    double* r_buf,
    double* p_buf,
    double* ap_buf,
    double* inv_diag,
    int max_iters,
    int& total_cg_iters
) {
    int nn = m->num_nodes;
    int ndof = nn * 3;
    // Extract 3x3 diagonal blocks from Memory 1 ($stvk_mem) and invert for block-Jacobi
    for (int i = 0; i < nn; i++) {
        if (m->fixed[i]) {
            for (int k = 0; k < 9; k++) inv_diag[i * 9 + k] = (k % 4 == 0) ? 1.0 : 0.0;
            continue;
        }
        double blk[9];
        stvk_mm_read_block(m->diag_blk_idx[i], blk);
        Mat3 d{};
        for (int r = 0; r < 3; r++)
            for (int c = 0; c < 3; c++)
                d.m[r][c] = blk[r * 3 + c];
        // Ensure positive-definite preconditioner
        if (fabs(d.det()) < 1e-12) d = Mat3::identity();
        Mat3 di = d.inverse();
        for (int r = 0; r < 3; r++)
            for (int c = 0; c < 3; c++)
                inv_diag[i * 9 + r * 3 + c] = di.m[r][c];
    }

    for (int k = 0; k < ndof; k++) {
        dx[k] = 0.0;
        r_buf[k] = rhs[k];
    }

    auto apply_precond = [&](const double* in, double* out) {
        for (int i = 0; i < nn; i++) {
            const double* m3 = &inv_diag[i * 9];
            const double* vi = &in[i * 3];
            double* vo = &out[i * 3];
            vo[0] = m3[0] * vi[0] + m3[1] * vi[1] + m3[2] * vi[2];
            vo[1] = m3[3] * vi[0] + m3[4] * vi[1] + m3[5] * vi[2];
            vo[2] = m3[6] * vi[0] + m3[7] * vi[1] + m3[8] * vi[2];
        }
    };

    apply_precond(r_buf, z_buf);
    for (int k = 0; k < ndof; k++) p_buf[k] = z_buf[k];

    double rz_old = relaxed_dot_free(r_buf, z_buf, m->fixed, nn);
    double r0_norm = sqrt(relaxed_dot_free(r_buf, r_buf, m->fixed, nn));
    if (r0_norm < 1e-11) return;

    for (int it = 0; it < max_iters; it++) {
        total_cg_iters++;
        stvk_mm_spmv(p_buf, ap_buf, m->fixed);
        double pap = relaxed_dot_free(p_buf, ap_buf, m->fixed, nn);
        if (fabs(pap) < 1e-20) break;
        double alpha = rz_old / pap;
        for (int k = 0; k < ndof; k++) {
            dx[k] += alpha * p_buf[k];
            r_buf[k] -= alpha * ap_buf[k];
        }
        double r_norm = sqrt(relaxed_dot_free(r_buf, r_buf, m->fixed, nn));
        if (r_norm < 1e-7 * r0_norm || r_norm < 1e-10) break;

        apply_precond(r_buf, z_buf);
        double rz_new = relaxed_dot_free(r_buf, z_buf, m->fixed, nn);
        if (fabs(rz_old) < 1e-24) break;
        double beta = rz_new / rz_old;
        for (int k = 0; k < ndof; k++) {
            p_buf[k] = z_buf[k] + beta * p_buf[k];
        }
        rz_old = rz_new;
    }
}

StvkMetrics solve_stvk_nonlinear(ShellMesh* m, const StvkMaterial& mat, int load_steps) {
    int nn = m->num_nodes;
    int ndof = nn * 3;
    double* zeros = (double*)glorp_calloc((size_t)m->csr_nnz * 9, sizeof(double));
    stvk_mm_upload_csr(nn, m->csr_nnz, m->csr_row_ptr, m->csr_col_idx, zeros);

    Vec3* res = (Vec3*)glorp_malloc((size_t)nn * sizeof(Vec3));
    Vec3* pos_save = (Vec3*)glorp_malloc((size_t)nn * sizeof(Vec3));
    double* dx = (double*)glorp_malloc((size_t)ndof * sizeof(double));
    double* z_buf = (double*)glorp_malloc((size_t)ndof * sizeof(double));
    double* r_buf = (double*)glorp_malloc((size_t)ndof * sizeof(double));
    double* p_buf = (double*)glorp_malloc((size_t)ndof * sizeof(double));
    double* ap_buf = (double*)glorp_malloc((size_t)ndof * sizeof(double));
    double* inv_diag = (double*)glorp_malloc((size_t)nn * 9 * sizeof(double));

    double energy = 0.0;
    double max_strain = 0.0;
    double final_res = 0.0;
    int newton_iters = 0;
    int cg_iters = 0;

    for (int step = 1; step <= load_steps; step++) {
        double load_factor = (double)step / (double)load_steps;
        for (int nit = 0; nit < 6; nit++) {
            assemble_stvk_system(m, mat, load_factor, res, &energy, &max_strain, true);
            double res_norm = sqrt(relaxed_dot_free((const double*)res, (const double*)res, m->fixed, nn));
            final_res = res_norm;
            if (res_norm < 1e-6) break;
            newton_iters++;

            solve_pcg_block_jacobi(m, (const double*)res, dx, z_buf, r_buf, p_buf, ap_buf, inv_diag, 48, cg_iters);

            // Backtracking Armijo line search on residual norm
            for (int i = 0; i < nn; i++) pos_save[i] = m->pos[i];
            double alpha = 1.0;
            for (int ls = 0; ls < 5; ls++) {
                for (int i = 0; i < nn; i++) {
                    if (!m->fixed[i]) {
                        m->pos[i] = pos_save[i] + Vec3{dx[i * 3] * alpha, dx[i * 3 + 1] * alpha, dx[i * 3 + 2] * alpha};
                    }
                }
                double e_try = 0.0, s_try = 0.0;
                assemble_stvk_system(m, mat, load_factor, res, &e_try, &s_try, false);
                double try_norm = sqrt(relaxed_dot_free((const double*)res, (const double*)res, m->fixed, nn));
                if (try_norm < res_norm || ls == 4) {
                    energy = e_try;
                    max_strain = s_try;
                    final_res = try_norm;
                    break;
                }
                alpha *= 0.5;
            }
        }
    }

    double disp_sum = 0.0;
    for (int i = 0; i < nn; i++) {
        disp_sum += (m->pos[i] - m->rest_pos[i]).norm();
    }

    uint64_t h = XXH64(m->pos, (size_t)nn * sizeof(Vec3), m->surf_vcache_hash);
    return {
        energy,
        max_strain,
        disp_sum / (double)nn,
        final_res,
        newton_iters,
        cg_iters,
        h
    };
}
