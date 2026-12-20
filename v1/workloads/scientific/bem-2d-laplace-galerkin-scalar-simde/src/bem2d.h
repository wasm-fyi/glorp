#ifndef GLORP_BEM2D_H
#define GLORP_BEM2D_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

typedef enum {
    BC_DIRICHLET = 0,
    BC_NEUMANN   = 1
} BcType;

typedef struct {
    double x0, y0;
    double x1, y1;
    double mx, my;   // midpoint
    double nx, ny;   // outward unit normal
    double len;      // panel length
    BcType bc_type;
    double bc_val;
} Panel2D;

typedef struct {
    int n;
    Panel2D *panels;
    double *G;       // [n * n]
    double *H;       // [n * n]
    double *A;       // [n * n]
    double *b;       // [n]
    double *x_sol;   // [n]
    double *u_bnd;   // [n]
    double *q_bnd;   // [n]
} BemSystem;

void bem_assemble_matrices(BemSystem *sys);
void bem_apply_bcs_and_build_system(BemSystem *sys);
bool bem_solve_lu_simd(int n, double *A, double *b, double *x);
void bem_recover_boundary_values(BemSystem *sys);
double bem_eval_interior(const BemSystem *sys, double px, double py);

#endif /* GLORP_BEM2D_H */
