#include "ks_dft.hpp"

void ks_init_atom(AtomDftState *st, const RadialGrid *grid, double Z) {
    memset(st, 0, sizeof(*st));
    st->Z = Z;

    if ((int32_t)Z == 10) {
        // Neon: 1s2 2s2 2p6
        st->num_shells = 3;
        st->shells[0] = {1, 0, 2.0, -30.0};
        st->shells[1] = {2, 0, 2.0, -1.6};
        st->shells[2] = {2, 1, 6.0, -0.6};
    } else if ((int32_t)Z == 18) {
        // Argon: 1s2 2s2 2p6 3s2 3p6
        st->num_shells = 5;
        st->shells[0] = {1, 0, 2.0, -115.0};
        st->shells[1] = {2, 0, 2.0, -11.0};
        st->shells[2] = {2, 1, 6.0, -8.5};
        st->shells[3] = {3, 0, 2.0, -1.0};
        st->shells[4] = {3, 1, 6.0, -0.45};
    } else {
        // Calcium (Z=20): 1s2 2s2 2p6 3s2 3p6 4s2
        st->num_shells = 6;
        st->shells[0] = {1, 0, 2.0, -144.0};
        st->shells[1] = {2, 0, 2.0, -15.0};
        st->shells[2] = {2, 1, 6.0, -12.0};
        st->shells[3] = {3, 0, 2.0, -1.6};
        st->shells[4] = {3, 1, 6.0, -0.9};
        st->shells[5] = {4, 0, 2.0, -0.22};
    }

    // Initial screened Thomas-Fermi-like potential V_eff(r) = -(1 + (Z-1)*exp(-alpha*r)) / r
    double alpha = 0.7 * pow(Z, 0.3333333333);
    for (int32_t i = 0; i < KS_NGRID; i++) {
        double r = grid->r[i];
        st->v_ext[i] = -Z / r;
        st->v_eff[i] = -(1.0 + (Z - 1.0) * exp(-alpha * r)) / r;
    }
}

void ks_compute_hartree(const RadialGrid *grid, const double *rho_rad, double *v_h) {
    // rho_rad(r) = 4*pi*r^2 * n(r)
    // V_H(r) = (1/r) * \int_0^r rho_rad(s) ds + \int_r^\infty (rho_rad(s)/s) ds
    // On log grid ds = s * dx:
    //   Q_in[i] = \int_0^{r_i} rho_rad(s) * s dx
    //   Phi_out[i] = \int_{r_i}^\infty rho_rad(s) dx
    const int32_t N = KS_NGRID;
    const double dx = grid->dx;
    double q_in[KS_NGRID];
    double phi_out[KS_NGRID];

    q_in[0] = 0.5 * rho_rad[0] * grid->r[0] * dx;
    for (int32_t i = 1; i < N; i++) {
        double f0 = rho_rad[i - 1] * grid->r[i - 1];
        double f1 = rho_rad[i] * grid->r[i];
        q_in[i] = q_in[i - 1] + 0.5 * (f0 + f1) * dx;
    }

    phi_out[N - 1] = 0.0;
    for (int32_t i = N - 2; i >= 0; i--) {
        phi_out[i] = phi_out[i + 1] + 0.5 * (rho_rad[i] + rho_rad[i + 1]) * dx;
    }

    for (int32_t i = 0; i < N; i++) {
        v_h[i] = q_in[i] / grid->r[i] + phi_out[i];
    }
}

void ks_compute_pz_lda_xc(const RadialGrid *grid, const double *rho_rad,
                          double *v_xc, double *eps_xc) {
    // Perdew-Zunger (1981) parameterization of Ceperley-Alder LDA exchange-correlation
    static constexpr double FOUR_PI = 12.56637061435917295;
    static constexpr double AX = -0.4581652932831429; // -(3/4)*(3/(2*pi))^(2/3)
    static constexpr double A_PZ =  0.0311;
    static constexpr double B_PZ = -0.0480;
    static constexpr double C_PZ =  0.0020;
    static constexpr double D_PZ = -0.0116;
    static constexpr double GAMMA = -0.1423;
    static constexpr double BETA1 =  1.0529;
    static constexpr double BETA2 =  0.3334;

    for (int32_t i = 0; i < KS_NGRID; i++) {
        double n = rho_rad[i] / (FOUR_PI * grid->r2[i]);
        if (n < 1e-30) {
            v_xc[i] = 0.0;
            eps_xc[i] = 0.0;
            continue;
        }
        double rs = pow(3.0 / (FOUR_PI * n), 1.0 / 3.0);
        double ex = AX / rs;
        double vx = (4.0 / 3.0) * ex;

        double ec, vc;
        if (rs < 1.0) {
            double ln_rs = log(rs);
            ec = A_PZ * ln_rs + B_PZ + C_PZ * rs * ln_rs + D_PZ * rs;
            vc = A_PZ * ln_rs + (B_PZ - A_PZ / 3.0) + (2.0 / 3.0) * C_PZ * rs * ln_rs +
                 ((2.0 * D_PZ - C_PZ) / 3.0) * rs;
        } else {
            double sq_rs = sqrt(rs);
            double denom = 1.0 + BETA1 * sq_rs + BETA2 * rs;
            ec = GAMMA / denom;
            vc = ec * (1.0 + (7.0 / 6.0) * BETA1 * sq_rs + (4.0 / 3.0) * BETA2 * rs) / denom;
        }
        eps_xc[i] = ex + ec;
        v_xc[i] = vx + vc;
    }
}

void ks_run_scf(const RadialGrid *grid, AtomDftState *st, int32_t max_scf) {
    const int32_t N = KS_NGRID;
    const double dx = grid->dx;
    const double mix = 0.35;

    for (int32_t iter = 0; iter < max_scf; iter++) {
        memset(st->rho_new, 0, sizeof(st->rho_new));
        double sum_eig = 0.0;

        for (int32_t s = 0; s < st->num_shells; s++) {
            OrbitalShell *sh = &st->shells[s];
            sh->eps = numerov_solve_orbital(grid, st->v_eff, sh->n, sh->l, st->Z,
                                            st->u_orb, st->k2_buf, sh->eps);
            sum_eig += sh->occ * sh->eps;
            // Accumulate radial electron density rho_rad = 4*pi*r^2 * n(r) = sum occ * r * u^2
            for (int32_t i = 0; i < N; i++) {
                st->rho_new[i] += sh->occ * grid->r[i] * st->u_orb[i] * st->u_orb[i];
            }
        }

        // Mix density if iter > 0 for smooth SCF convergence
        if (iter == 0) {
            memcpy(st->rho, st->rho_new, sizeof(st->rho));
        } else {
            for (int32_t i = 0; i < N; i++) {
                st->rho[i] = (1.0 - mix) * st->rho[i] + mix * st->rho_new[i];
            }
        }

        ks_compute_hartree(grid, st->rho, st->v_hartree);
        ks_compute_pz_lda_xc(grid, st->rho, st->v_xc, st->eps_xc);

        // New effective potential & potential residual
        double max_diff = 0.0;
        for (int32_t i = 0; i < N; i++) {
            double v_new = st->v_ext[i] + st->v_hartree[i] + st->v_xc[i];
            double d = fabs(v_new - st->v_eff[i]) * grid->r[i]; // r-weighted residual
            if (d > max_diff) max_diff = d;
            st->v_eff_next[i] = (1.0 - mix) * st->v_eff[i] + mix * v_new;
        }
        memcpy(st->v_eff, st->v_eff_next, sizeof(st->v_eff));

        // Compute Kohn-Sham energy components
        double e_h = 0.0, e_xc = 0.0, e_vxc = 0.0, e_ext = 0.0;
        for (int32_t i = 0; i < N; i++) {
            double w = (i == 0 || i == N - 1) ? 0.5 : 1.0;
            double dV = w * st->rho[i] * grid->r[i] * dx;
            e_h   += 0.5 * st->v_hartree[i] * dV;
            e_xc  += st->eps_xc[i] * dV;
            e_vxc += st->v_xc[i] * dV;
            e_ext += st->v_ext[i] * dV;
        }
        st->E_hartree = e_h;
        st->E_xc = e_xc;
        st->E_ext = e_ext;
        st->E_tot = sum_eig - e_h + e_xc - e_vxc;
        st->E_kin = st->E_tot - e_ext - e_h - e_xc;
        st->scf_diff = max_diff;
        st->scf_iters = iter + 1;

        if (iter > 4 && max_diff < 1e-6) {
            break;
        }
    }
}
