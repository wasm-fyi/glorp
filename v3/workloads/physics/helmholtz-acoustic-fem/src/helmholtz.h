#ifndef HELMHOLTZ_H
#define HELMHOLTZ_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include <math.h>

#ifdef __cplusplus
extern "C" {
#endif

void glorp_heap_reset(void);
void *glorp_malloc(size_t size);
void glorp_free(void *ptr);

/* Wasm 3.0 WAT helpers (exceptions + typed-function-references) */
int32_t helmholtz_guarded_solve_check(double h_subdiag, double tol, double res_ratio);
double helmholtz_eval_bc_ref(int32_t bc_kind, double freq_k, double pos_y);
int32_t helmholtz_extconst_tag(void);

typedef struct {
    double re;
    double im;
} c64;

static inline c64 c_make(double r, double i) { c64 z = {r, i}; return z; }
static inline c64 c_add(c64 a, c64 b) { return c_make(a.re + b.re, a.im + b.im); }
static inline c64 c_sub(c64 a, c64 b) { return c_make(a.re - b.re, a.im - b.im); }
static inline c64 c_mul(c64 a, c64 b) {
    return c_make(a.re * b.re - a.im * b.im, a.re * b.im + a.im * b.re);
}
static inline c64 c_conj(c64 a) { return c_make(a.re, -a.im); }
static inline double c_abs2(c64 a) { return a.re * a.re + a.im * a.im; }
static inline double c_abs(c64 a) { return sqrt(c_abs2(a)); }
static inline c64 c_div(c64 a, c64 b) {
    double d = c_abs2(b);
    if (d < 1e-30) d = 1e-30;
    return c_make((a.re * b.re + a.im * b.im) / d, (a.im * b.re - a.re * b.im) / d);
}

enum {
    BC_INTERIOR = 0,
    BC_INLET    = 1,
    BC_OUTLET   = 2,
    BC_POROUS   = 3
};

typedef struct {
    int n0, n1, n2;
} Tri;

typedef struct {
    int n0, n1;
    int bc_kind;
    double length;
} BEdge;

typedef struct {
    int n_nodes;
    int n_tris;
    int n_bedges;
    double *x;
    double *y;
    Tri *tris;
    BEdge *bedges;
} AcousticMesh;

typedef struct {
    int n;
    int nnz;
    int *row_ptr;
    int *col_idx;
    int *diag_idx;
    double *K_val;   /* real stiffness K */
    double *M_val;   /* real mass M */
    c64 *C_val;      /* complex boundary impedance matrix C */
    c64 *A_val;      /* assembled complex matrix A = K - k^2 M + i k C */
    c64 *ilu_val;    /* complex ILU(0) preconditioner factors */
} ComplexCSR;

AcousticMesh *build_muffler_mesh(int nx_in, int nx_ch, int nx_out, int ny_duct, int ny_ch);
AcousticMesh *build_cavity_mesh(int nx, int ny);

ComplexCSR *csr_build_sparsity(const AcousticMesh *mesh);
void fem_assemble_base_matrices(const AcousticMesh *mesh, ComplexCSR *csr);
void fem_assemble_frequency(const AcousticMesh *mesh, ComplexCSR *csr, double k_wave, double damping_shift, c64 *rhs);

int csr_compute_ilu0(ComplexCSR *csr);
int gmres_solve_complex(ComplexCSR *csr, const c64 *rhs, c64 *x_sol, int restart_m, int max_restarts, double tol, double *out_rel_res);

#ifdef __cplusplus
}
#endif

#endif
