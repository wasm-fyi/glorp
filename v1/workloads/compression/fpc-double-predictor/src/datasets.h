#ifndef DATASETS_H
#define DATASETS_H

#include <stddef.h>

/* Populate `out` (length 1536) with 512 RK4 steps of Lorenz (x, y, z) trajectory. */
void gen_lorenz_rk4(double *out, size_t n_doubles);

/* Populate `out` (length 1536) with 1D heat diffusion grid (32 nodes x 48 steps). */
void gen_heat_diffusion(double *out, size_t n_doubles);

/* Populate `out` (length 1024) with Kepler 2-body orbital state (r, theta, vx, vy). */
void gen_kepler_orbit(double *out, size_t n_doubles);

/* Populate `out` (length 1024) with Black-Scholes grid + IEEE-754 special patterns. */
void gen_blackscholes_and_edges(double *out, size_t n_doubles);

#endif /* DATASETS_H */
