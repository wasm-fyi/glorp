#ifndef SPEC_SPARSIFY_H
#define SPEC_SPARSIFY_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    int32_t u;
    int32_t v;
    double w;
} WEdge;

typedef struct {
    int32_t to;
    double w;
} AdjItem;

typedef struct {
    int32_t n;
    int32_t m;
    WEdge *edges;
    int32_t *head;
    AdjItem *adj;
    double *diag;
} LapGraph;

typedef struct {
    int32_t n;
    int32_t m_orig;
    int32_t m_sparse;
    double foster_sum;
    double max_rel_err;
    double avg_rel_err;
    uint64_t digest;
} SparsifyResult;

LapGraph *build_lap_graph(int32_t n, WEdge *edges, int32_t m);
void lap_matvec(const LapGraph *g, const double *x, double *y);
double lap_quad_form(const LapGraph *g, const double *x);
void project_zero_mean(int32_t n, double *x);

int32_t cg_solve_laplacian(const LapGraph *g, const double *b, double *x, double tol, int32_t max_iters);
SparsifyResult run_spectral_sparsify(const LapGraph *g, double eps, int32_t jl_dims, uint64_t seed);

#endif
