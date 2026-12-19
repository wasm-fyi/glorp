#ifndef MATTING_H
#define MATTING_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

#define MAT_W          96
#define MAT_H          96
#define MAT_N          (MAT_W * MAT_H)
#define MAT_WIN_RAD    1
#define MAT_WIN_SIZE   9
#define MAT_STENCIL_D  5
#define MAT_STENCIL_SZ 25
#define MAT_EPS        1e-5
#define MAT_LAMBDA     100.0
#define MAT_MAX_ITERS  140

enum {
    TRIMAP_UNKNOWN = 0,
    TRIMAP_BG      = 1,
    TRIMAP_FG      = 2
};

typedef struct {
    int width;
    int height;
    /* Planar RGB in [0, 1] */
    double *r;
    double *g;
    double *b;
} RgbImageD;

typedef struct {
    int n;
    int nnz;
    int *row_ptr;
    int *col_idx;
    double *val;
    double *diag_inv;
} CsrMatrix;

typedef struct {
    RgbImageD img;
    uint8_t *trimap;
    double *gt_alpha;
    double *rhs;
    double *alpha;
    int unknown_count;
    int fg_count;
    int bg_count;
} MattingProblem;

typedef struct {
    int iterations;
    double initial_res_norm;
    double final_res_norm;
    double lap_energy;
    double sad_error;
    double mse_error;
} PcgStats;

static inline double mat_clampd(double v, double lo, double hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

static inline int mat_clampi(int v, int lo, int hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

void matting_build_scene(MattingProblem *prob);
void matting_assemble_laplacian_csr(const MattingProblem *prob, CsrMatrix *csr, double *rhs_out);
void matting_solve_pcg(const CsrMatrix *csr, const double *rhs, double *alpha, PcgStats *stats);
double matting_eval_quadratic(const CsrMatrix *csr, const double *alpha, const uint8_t *trimap);
void matting_unmix_fg_bg(const MattingProblem *prob, RgbImageD *fg_out, RgbImageD *bg_out);

#endif /* MATTING_H */
