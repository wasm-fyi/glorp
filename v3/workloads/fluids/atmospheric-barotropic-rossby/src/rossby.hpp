#ifndef ROSSBY_HPP
#define ROSSBY_HPP

#include <stdint.h>
#include <stddef.h>

namespace rossby {

static constexpr int TRUNC_N = 21;   /* Triangular truncation T21 */
static constexpr int N_LON   = 64;   /* Gaussian grid longitudes */
static constexpr int N_LAT   = 32;   /* Gaussian grid latitudes */
static constexpr int N_SPEC  = ((TRUNC_N + 1) * (TRUNC_N + 2)) / 2; /* 253 complex modes (m <= n <= 21) */

static constexpr double EARTH_RADIUS = 6.37122e6;
static constexpr double OMEGA        = 7.292115e-5;

struct Complex64 {
    double re;
    double im;
};

struct SpectralTables {
    double mu[N_LAT];       /* sin(lat) Gaussian nodes */
    double cos_lat[N_LAT];  /* sqrt(1 - mu^2) */
    double weight[N_LAT];   /* Gauss-Legendre quadrature weights */
    double coriolis[N_LAT]; /* 2 * OMEGA * mu */
    double inv_lap[N_SPEC]; /* -a^2 / (n*(n+1)) for psi from zeta */
    double biharm[N_SPEC];  /* (n*(n+1)/a^2)^2 for hyperdiffusion */
    int mode_n[N_SPEC];
    int mode_m[N_SPEC];
    int mode_idx[TRUNC_N + 1][TRUNC_N + 1]; /* [m][n] -> flat index */
};

struct RossbyModel {
    SpectralTables tbl;
    Complex64 zeta[N_SPEC];     /* Spectral relative vorticity */
    Complex64 topo_spec[N_SPEC];/* Spectral orographic forcing */
    double u_grid[N_LAT * N_LON];
    double v_grid[N_LAT * N_LON];
    double eta_grid[N_LAT * N_LON]; /* Absolute vorticity zeta + f */
    double topo_grid[N_LAT * N_LON];
    void *fft_fwd;
    void *fft_inv;
    double kinetic_energy;
    double enstrophy;
    int step_count;
};

void init_tables(RossbyModel &m);
void init_rossby_haurwitz_state(RossbyModel &m);
void spectral_to_grid(RossbyModel &m, const Complex64 *zeta_in);
void compute_vorticity_tendency(RossbyModel &m, const Complex64 *zeta_in, Complex64 *dzeta_dt);
void run_simulation(RossbyModel &m, int num_steps, double dt);

} /* namespace rossby */

extern "C" {
void rossby_mm_reset(void);
void rossby_mm_write_pnm(int32_t idx, double val);
void rossby_mm_write_hnm(int32_t idx, double val);
double rossby_mm_read_pnm(int32_t idx);
double rossby_mm_read_hnm(int32_t idx);
}

#endif /* ROSSBY_HPP */
