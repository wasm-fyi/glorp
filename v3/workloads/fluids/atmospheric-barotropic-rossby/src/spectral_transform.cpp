#include "rossby.hpp"
#include "kiss_fftr.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

namespace rossby {

/* Compute Gauss-Legendre nodes mu_j and weights w_j on [-1, 1] via Newton iteration */
static void compute_gauss_legendre(int n, double *nodes, double *weights) {
    int half = (n + 1) / 2;
    for (int i = 0; i < half; ++i) {
        double z = cos(M_PI * ((double)i + 0.75) / ((double)n + 0.5));
        double pp = 0.0;
        for (int it = 0; it < 20; ++it) {
            double p1 = 1.0;
            double p2 = 0.0;
            for (int j = 1; j <= n; ++j) {
                double p3 = p2;
                p2 = p1;
                p1 = ((2.0 * (double)j - 1.0) * z * p2 - ((double)j - 1.0) * p3) / (double)j;
            }
            pp = (double)n * (z * p1 - p2) / (z * z - 1.0);
            double z1 = z;
            z = z1 - p1 / pp;
            if (fabs(z - z1) < 1e-14) break;
        }
        nodes[i] = -z;
        nodes[n - 1 - i] = z;
        double w = 2.0 / ((1.0 - z * z) * pp * pp);
        weights[i] = w;
        weights[n - 1 - i] = w;
    }
}

void init_tables(RossbyModel &m) {
    rossby_mm_reset();
    compute_gauss_legendre(N_LAT, m.tbl.mu, m.tbl.weight);

    for (int j = 0; j < N_LAT; ++j) {
        double mu = m.tbl.mu[j];
        m.tbl.cos_lat[j] = sqrt(1.0 - mu * mu);
        m.tbl.coriolis[j] = 2.0 * OMEGA * mu;
    }

    int idx = 0;
    for (int mm = 0; mm <= TRUNC_N; ++mm) {
        for (int nn = mm; nn <= TRUNC_N; ++nn) {
            m.tbl.mode_m[idx] = mm;
            m.tbl.mode_n[idx] = nn;
            m.tbl.mode_idx[mm][nn] = idx;
            if (nn == 0) {
                m.tbl.inv_lap[idx] = 0.0;
                m.tbl.biharm[idx] = 0.0;
            } else {
                double lap = -(double)nn * (double)(nn + 1) / (EARTH_RADIUS * EARTH_RADIUS);
                m.tbl.inv_lap[idx] = 1.0 / lap;
                m.tbl.biharm[idx] = lap * lap;
            }
            ++idx;
        }
    }

    /* Compute orthonormalized associated Legendre polynomials P_n^m(mu) and H_n^m(mu) */
    for (int j = 0; j < N_LAT; ++j) {
        double mu = m.tbl.mu[j];
        double cos_phi = m.tbl.cos_lat[j];

        double p_col[TRUNC_N + 2];
        for (int mm = 0; mm <= TRUNC_N; ++mm) {
            /* Sectoral recurrence: P_m^m(mu) */
            double pmm = sqrt(0.5); /* P_0^0 */
            for (int k = 1; k <= mm; ++k) {
                pmm *= sqrt((2.0 * (double)k + 1.0) / (2.0 * (double)k)) * cos_phi;
            }
            p_col[mm] = pmm;
            if (mm + 1 <= TRUNC_N) {
                p_col[mm + 1] = sqrt(2.0 * (double)mm + 3.0) * mu * pmm;
            }
            for (int nn = mm + 2; nn <= TRUNC_N; ++nn) {
                double a = sqrt((4.0 * nn * nn - 1.0) / (double)(nn * nn - mm * mm));
                double b = sqrt(((double)((nn - 1) * (nn - 1) - mm * mm)) / (4.0 * (nn - 1) * (nn - 1) - 1.0));
                p_col[nn] = a * (mu * p_col[nn - 1] - b * p_col[nn - 2]);
            }

            for (int nn = mm; nn <= TRUNC_N; ++nn) {
                int midx = m.tbl.mode_idx[mm][nn];
                double pnm = p_col[nn];
                double hnm = 0.0;
                if (nn > mm) {
                    double eps = sqrt((double)(nn * nn - mm * mm) / (4.0 * nn * nn - 1.0));
                    hnm = (double)nn * mu * pnm - (double)(2 * nn + 1) * eps * p_col[nn - 1];
                } else {
                    hnm = (double)nn * mu * pnm;
                }
                int store_idx = j * N_SPEC + midx;
                rossby_mm_write_pnm(store_idx, pnm);
                rossby_mm_write_hnm(store_idx, hnm);
            }
        }
    }

    m.fft_fwd = kiss_fftr_alloc(N_LON, 0, nullptr, nullptr);
    m.fft_inv = kiss_fftr_alloc(N_LON, 1, nullptr, nullptr);
}

void spectral_to_grid(RossbyModel &m, const Complex64 *zeta_in) {
    kiss_fftr_cfg inv_cfg = (kiss_fftr_cfg)m.fft_inv;
    kiss_fft_cpx spec_z[N_LON / 2 + 1];
    kiss_fft_cpx spec_u[N_LON / 2 + 1];
    kiss_fft_cpx spec_v[N_LON / 2 + 1];
    kiss_fft_scalar lon_buf[N_LON];

    for (int j = 0; j < N_LAT; ++j) {
        double cos_phi = m.tbl.cos_lat[j];
        double inv_a_cos = 1.0 / (EARTH_RADIUS * cos_phi);
        memset(spec_z, 0, sizeof(spec_z));
        memset(spec_u, 0, sizeof(spec_u));
        memset(spec_v, 0, sizeof(spec_v));

        for (int mm = 0; mm <= TRUNC_N; ++mm) {
            double zr = 0.0, zi = 0.0;
            double ur = 0.0, ui = 0.0;
            double vr = 0.0, vi = 0.0;

            for (int nn = mm; nn <= TRUNC_N; ++nn) {
                int midx = m.tbl.mode_idx[mm][nn];
                int tidx = j * N_SPEC + midx;
                double pnm = rossby_mm_read_pnm(tidx);
                double hnm = rossby_mm_read_hnm(tidx);
                double psi_scale = m.tbl.inv_lap[midx];

                v128_t vz = wasm_v128_load(&zeta_in[midx].re);
                v128_t vp = wasm_f64x2_splat(pnm);
                v128_t vh = wasm_f64x2_splat(-psi_scale * hnm * inv_a_cos);
                v128_t vv = wasm_f64x2_splat(psi_scale * (double)mm * pnm * inv_a_cos);

                v128_t z_acc = wasm_f64x2_make(zr, zi);
                v128_t u_acc = wasm_f64x2_make(ur, ui);
                v128_t v_acc = wasm_f64x2_make(vr, vi);

                z_acc = wasm_f64x2_relaxed_madd(vz, vp, z_acc);
                u_acc = wasm_f64x2_relaxed_madd(vz, vh, u_acc);
                v_acc = wasm_f64x2_relaxed_madd(vz, vv, v_acc);

                zr = wasm_f64x2_extract_lane(z_acc, 0);
                zi = wasm_f64x2_extract_lane(z_acc, 1);
                ur = wasm_f64x2_extract_lane(u_acc, 0);
                ui = wasm_f64x2_extract_lane(u_acc, 1);
                vr = wasm_f64x2_extract_lane(v_acc, 0);
                vi = wasm_f64x2_extract_lane(v_acc, 1);
            }

            spec_z[mm].r = (kiss_fft_scalar)zr;
            spec_z[mm].i = (kiss_fft_scalar)zi;
            spec_u[mm].r = (kiss_fft_scalar)ur;
            spec_u[mm].i = (kiss_fft_scalar)ui;
            /* d/dlambda multiplies by i*m => (vr + i*vi) * i = -vi + i*vr */
            spec_v[mm].r = (kiss_fft_scalar)(-vi);
            spec_v[mm].i = (kiss_fft_scalar)(vr);
        }

        double cor = m.tbl.coriolis[j];
        double scale = 1.0 / (double)N_LON;

        kiss_fftri(inv_cfg, spec_z, lon_buf);
        for (int i = 0; i < N_LON; ++i) {
            m.eta_grid[j * N_LON + i] = (double)lon_buf[i] * scale + cor;
        }
        kiss_fftri(inv_cfg, spec_u, lon_buf);
        for (int i = 0; i < N_LON; ++i) {
            m.u_grid[j * N_LON + i] = (double)lon_buf[i] * scale;
        }
        kiss_fftri(inv_cfg, spec_v, lon_buf);
        for (int i = 0; i < N_LON; ++i) {
            m.v_grid[j * N_LON + i] = (double)lon_buf[i] * scale;
        }
    }
}

void compute_vorticity_tendency(RossbyModel &m, const Complex64 *zeta_in, Complex64 *dzeta_dt) {
    spectral_to_grid(m, zeta_in);
    memset(dzeta_dt, 0, sizeof(Complex64) * N_SPEC);

    kiss_fftr_cfg fwd_cfg = (kiss_fftr_cfg)m.fft_fwd;
    kiss_fft_scalar flux_a[N_LON];
    kiss_fft_scalar flux_b[N_LON];
    kiss_fft_cpx spec_a[N_LON / 2 + 1];
    kiss_fft_cpx spec_b[N_LON / 2 + 1];

    for (int j = 0; j < N_LAT; ++j) {
        double cos_phi = m.tbl.cos_lat[j];
        double inv_a_cos2 = 1.0 / (EARTH_RADIUS * cos_phi * cos_phi);
        double wj = m.tbl.weight[j];

        for (int i = 0; i < N_LON; ++i) {
            int g = j * N_LON + i;
            double eta = m.eta_grid[g] + 1.5e-5 * m.topo_grid[g];
            /* Fluxes weighted by cos(phi) for spherical divergence */
            flux_a[i] = (kiss_fft_scalar)(m.u_grid[g] * eta * cos_phi);
            flux_b[i] = (kiss_fft_scalar)(m.v_grid[g] * eta * cos_phi);
        }

        kiss_fftr(fwd_cfg, flux_a, spec_a);
        kiss_fftr(fwd_cfg, flux_b, spec_b);

        for (int mm = 0; mm <= TRUNC_N; ++mm) {
            double ar = (double)spec_a[mm].r;
            double ai = (double)spec_a[mm].i;
            double br = (double)spec_b[mm].r;
            double bi = (double)spec_b[mm].i;

            /* -d(u*eta*cos)/dlam -> (-i*m)*(ar + i*ai) = m*ai - i*m*ar */
            double term_a_re = (double)mm * ai * wj * inv_a_cos2;
            double term_a_im = -(double)mm * ar * wj * inv_a_cos2;
            double term_b_re = br * wj * inv_a_cos2;
            double term_b_im = bi * wj * inv_a_cos2;

            v128_t va = wasm_f64x2_make(term_a_re, term_a_im);
            v128_t vb = wasm_f64x2_make(term_b_re, term_b_im);

            for (int nn = mm; nn <= TRUNC_N; ++nn) {
                int midx = m.tbl.mode_idx[mm][nn];
                int tidx = j * N_SPEC + midx;
                double pnm = rossby_mm_read_pnm(tidx);
                double hnm = rossby_mm_read_hnm(tidx);

                v128_t acc = wasm_v128_load(&dzeta_dt[midx].re);
                acc = wasm_f64x2_relaxed_madd(va, wasm_f64x2_splat(pnm), acc);
                acc = wasm_f64x2_relaxed_madd(vb, wasm_f64x2_splat(hnm), acc);
                wasm_v128_store(&dzeta_dt[midx].re, acc);
            }
        }
    }
}

} /* namespace rossby */
