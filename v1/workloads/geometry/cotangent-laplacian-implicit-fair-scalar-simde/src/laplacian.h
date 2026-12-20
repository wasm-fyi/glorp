#ifndef LAPLACIAN_H
#define LAPLACIAN_H

#include "mesh.h"

typedef struct {
    int32_t n;
    int32_t nnz;
    int32_t *row_ptr;
    int32_t *col_idx;
    double *stiff_val;   // Cotangent stiffness matrix S (SPD on interior, S_ii > 0, S_ij <= 0)
    double *mass_diag;   // Meyer-Desbrun mixed Voronoi vertex area M_i
    double *sys_val;     // Implicit Euler system matrix A = M + dt * S
    double *inv_diag;    // Jacobi preconditioner 1 / A_ii
} CotanCSR;

CotanCSR *cotan_csr_alloc(const TriMesh *m);
void cotan_csr_assemble(CotanCSR *csr, const TriMesh *m, double dt);
double cotan_dirichlet_energy(const CotanCSR *csr, const TriMesh *m);

#endif
