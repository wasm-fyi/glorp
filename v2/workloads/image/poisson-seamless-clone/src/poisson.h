#ifndef POISSON_H
#define POISSON_H

#include <stdint.h>
#include <stddef.h>

#define IMG_W 128
#define IMG_H 128
#define N_PIX (IMG_W * IMG_H)

#define COARSE_W 64
#define COARSE_H 64
#define COARSE_PIX (COARSE_W * COARSE_H)

typedef enum {
    CLONE_NORMAL = 0,
    CLONE_MIXED = 1,
    CLONE_TINTED = 2
} CloneMode;

typedef struct {
    float *ch[3]; /* Planar R, G, B (each N_PIX floats, 16-byte aligned) */
} PlanarImage;

typedef struct {
    PlanarImage target;
    PlanarImage source;
    PlanarImage rhs;
    PlanarImage solution;
    uint8_t *mask;       /* N_PIX: 1 = interior solve region, 0 = fixed target boundary */
    float *res_fine;     /* N_PIX residual scratch */
    float *rhs_coarse;   /* COARSE_PIX coarse RHS */
    float *sol_coarse;   /* COARSE_PIX coarse error solution */
    uint8_t *mask_coarse;/* COARSE_PIX coarse mask */
    uint8_t *out_rgba8;  /* N_PIX * 4 quantized output */
} PoissonWorkspace;

typedef struct {
    double initial_residual;
    double final_residual;
    uint32_t mask_pixels;
    uint64_t seam_energy_q16;
} SolveStats;

void synthesize_clone_scene(uint32_t scene_id, PoissonWorkspace *ws, CloneMode *out_mode);
void build_guidance_divergence(PoissonWorkspace *ws, CloneMode mode);
void solve_poisson_multigrid_sor(PoissonWorkspace *ws, float omega, SolveStats *stats);
void quantize_planar_to_rgba8(const PlanarImage *img, uint8_t *out_rgba8);

#endif /* POISSON_H */
