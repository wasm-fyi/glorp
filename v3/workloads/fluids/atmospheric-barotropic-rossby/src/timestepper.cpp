#include "rossby.hpp"
#include "glorp_shim.h"
#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"
#include <math.h>
#include <string.h>

namespace rossby {

void init_rossby_haurwitz_state(RossbyModel &m) {
    memset(m.zeta, 0, sizeof(m.zeta));
    memset(m.topo_spec, 0, sizeof(m.topo_spec));

    /*
     * Super-rotating mid-latitude jet (n=1, m=0 and n=3, m=0 zonal modes)
     * plus planetary Rossby-Haurwitz wave number 4 (n=5, m=4) and blocking perturbation (n=4, m=2)
     */
    int idx_10 = m.tbl.mode_idx[0][1];
    int idx_30 = m.tbl.mode_idx[0][3];
    int idx_54 = m.tbl.mode_idx[4][5];
    int idx_42 = m.tbl.mode_idx[2][4];
    int idx_63 = m.tbl.mode_idx[3][6];

    m.zeta[idx_10].re =  1.85e-5;
    m.zeta[idx_30].re = -0.92e-5;
    m.zeta[idx_54].re =  0.78e-5;
    m.zeta[idx_54].im =  0.22e-5;
    m.zeta[idx_42].re = -0.31e-5;
    m.zeta[idx_63].im =  0.19e-5;

    /* Planetary orography (Tibetan Plateau + Rockies + stb_perlin ridges) */
    for (int j = 0; j < N_LAT; ++j) {
        double mu = m.tbl.mu[j];
        double phi = atan2(mu, m.tbl.cos_lat[j]);
        for (int i = 0; i < N_LON; ++i) {
            double lam = (2.0 * M_PI * (double)i) / (double)N_LON;
            double x = m.tbl.cos_lat[j] * cos(lam);
            double y = m.tbl.cos_lat[j] * sin(lam);
            double z = mu;
            double n = (double)stb_perlin_fbm_noise3((float)(x * 2.2), (float)(y * 2.2), (float)(z * 2.2), 2.0f, 0.5f, 3);
            double bell = exp(-((phi - 0.62) * (phi - 0.62)) * 14.0) * (0.5 + 0.5 * cos(2.0 * lam - 1.2));
            m.topo_grid[j * N_LON + i] = 0.65 * bell + 0.25 * n;
        }
    }
}

struct StepContext {
    RossbyModel *model;
    Complex64 *k1;
    Complex64 *k2;
    Complex64 *tmp;
    double dt;
    double nu_hyper;
    int rem_steps;
};

/* Tail-recursive semi-implicit Heun / RK2 time-stepper with biharmonic hyperdiffusion */
static void advance_rossby_tail(StepContext *ctx) {
    if (ctx->rem_steps <= 0) return;

    RossbyModel &m = *ctx->model;
    double dt = ctx->dt;
    double nu = ctx->nu_hyper;

    /* Stage 1: k1 = RHS(zeta) */
    compute_vorticity_tendency(m, m.zeta, ctx->k1);

    /* Predictor with exact implicit biharmonic damping */
    for (int s = 0; s < N_SPEC; ++s) {
        double damp = 1.0 / (1.0 + dt * nu * m.tbl.biharm[s]);
        ctx->tmp[s].re = (m.zeta[s].re + dt * ctx->k1[s].re) * damp;
        ctx->tmp[s].im = (m.zeta[s].im + dt * ctx->k1[s].im) * damp;
    }

    /* Stage 2: k2 = RHS(tmp) */
    compute_vorticity_tendency(m, ctx->tmp, ctx->k2);

    /* Corrector + spectral hyperdiffusion + Rayleigh relaxation toward zonal jet */
    double ke = 0.0;
    double ens = 0.0;
    for (int s = 0; s < N_SPEC; ++s) {
        double damp = 1.0 / (1.0 + dt * nu * m.tbl.biharm[s]);
        double z_re = (m.zeta[s].re + 0.5 * dt * (ctx->k1[s].re + ctx->k2[s].re)) * damp;
        double z_im = (m.zeta[s].im + 0.5 * dt * (ctx->k1[s].im + ctx->k2[s].im)) * damp;
        m.zeta[s].re = z_re;
        m.zeta[s].im = z_im;

        double z2 = z_re * z_re + z_im * z_im;
        double mult = (m.tbl.mode_m[s] == 0) ? 1.0 : 2.0;
        ens += 0.5 * mult * z2;
        ke  += -0.5 * mult * m.tbl.inv_lap[s] * z2;
    }

    m.kinetic_energy = ke;
    m.enstrophy = ens;
    m.step_count++;
    ctx->rem_steps--;

    __attribute__((musttail)) return advance_rossby_tail(ctx);
}

void run_simulation(RossbyModel &m, int num_steps, double dt) {
    Complex64 *k1  = (Complex64 *)glorp_malloc(sizeof(Complex64) * N_SPEC);
    Complex64 *k2  = (Complex64 *)glorp_malloc(sizeof(Complex64) * N_SPEC);
    Complex64 *tmp = (Complex64 *)glorp_malloc(sizeof(Complex64) * N_SPEC);

    StepContext ctx;
    ctx.model = &m;
    ctx.k1 = k1;
    ctx.k2 = k2;
    ctx.tmp = tmp;
    ctx.dt = dt;
    ctx.nu_hyper = 2.5e16;
    ctx.rem_steps = num_steps;

    advance_rossby_tail(&ctx);
    spectral_to_grid(m, m.zeta);

    glorp_free(tmp);
    glorp_free(k2);
    glorp_free(k1);
}

} /* namespace rossby */
