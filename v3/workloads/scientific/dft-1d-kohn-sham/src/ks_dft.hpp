#ifndef KS_DFT_HPP
#define KS_DFT_HPP

#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

static constexpr int32_t KS_NGRID = 512;
static constexpr int32_t KS_MAX_SHELLS = 8;

struct OrbitalShell {
    int32_t n;
    int32_t l;
    double occ;
    double eps;
};

struct RadialGrid {
    double r[KS_NGRID];
    double r2[KS_NGRID];
    double sqrt_r[KS_NGRID];
    double dx;
    double h2; // dx^2 / 12
};

struct AtomDftState {
    double Z;
    int32_t num_shells;
    OrbitalShell shells[KS_MAX_SHELLS];

    double rho[KS_NGRID];       // 4*pi*r^2 * n(r) = radial electron density
    double rho_new[KS_NGRID];
    double v_ext[KS_NGRID];     // -Z / r
    double v_hartree[KS_NGRID];
    double v_xc[KS_NGRID];
    double eps_xc[KS_NGRID];
    double v_eff[KS_NGRID];
    double v_eff_next[KS_NGRID];
    double u_orb[KS_NGRID];
    double k2_buf[KS_NGRID];

    double E_kin;
    double E_ext;
    double E_hartree;
    double E_xc;
    double E_tot;
    double scf_diff;
    int32_t scf_iters;
};

extern "C" {
__attribute__((import_module("ks_hints"), import_name("ks_count_nodes_hinted")))
int32_t ks_count_nodes_hinted(const double *u_ptr, const double *k2_ptr, int32_t n);
}

void ks_init_grid(RadialGrid *grid, double Z);
void ks_init_atom(AtomDftState *st, const RadialGrid *grid, double Z);

double numerov_solve_orbital(const RadialGrid *grid, const double *v_eff,
                             int32_t n_qn, int32_t l_qn, double Z,
                             double *u_out, double *k2_buf, double e_hint);

void ks_compute_hartree(const RadialGrid *grid, const double *rho_rad, double *v_h);
void ks_compute_pz_lda_xc(const RadialGrid *grid, const double *rho_rad,
                          double *v_xc, double *eps_xc);
void ks_run_scf(const RadialGrid *grid, AtomDftState *st, int32_t max_scf);

#endif // KS_DFT_HPP
