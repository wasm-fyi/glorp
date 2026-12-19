#ifndef GK15_H
#define GK15_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

#define QUAD_MAX_HEAP 256

typedef enum {
    INTEG_LORENTZIAN = 0,
    INTEG_OSCILLATORY = 1,
    INTEG_ENDPOINT_SING = 2,
    INTEG_GIBBS_KINK = 3,
    INTEG_CHIRP = 4,
    INTEG_MULTI_GAUSS = 5
} IntegrandKind;

typedef struct {
    double a;
    double b;
    double val;
    double err;
} QuadInterval; /* exactly 32 bytes */

typedef struct {
    QuadInterval items[QUAD_MAX_HEAP];
    int32_t size;
    double total_val;
    double total_err;
    int32_t evals;
    int32_t subdivisions;
} QuadHeap;

typedef struct {
    double integral;
    double err_est;
    int32_t evals;
    int32_t subdivisions;
    uint32_t heap_fp;
} QuadResult;

__attribute__((import_module("quad_hints"), import_name("quad_check_tol_hinted")))
int32_t quad_check_tol_hinted(double total_err, double total_val, double abs_tol, double rel_tol);

__attribute__((import_module("quad_hints"), import_name("quad_heap_sift_down_hinted")))
void quad_heap_sift_down_hinted(QuadInterval *arr, int32_t n, int32_t idx);

double eval_integrand(IntegrandKind kind, double x);
QuadInterval gk15_eval_interval(IntegrandKind kind, double a, double b, int32_t *eval_counter);
QuadResult gk15_integrate_adaptive(IntegrandKind kind, double a, double b,
                                   double abs_tol, double rel_tol, int32_t max_subdiv);

#endif /* GK15_H */
