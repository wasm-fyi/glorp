#ifndef HORN_SCHUNCK_FLOW_H
#define HORN_SCHUNCK_FLOW_H

#include <stdint.h>
#include <stddef.h>

#define HS_W 128
#define HS_H 128
#define HS_N (HS_W * HS_H)

typedef struct {
    float *i0;
    float *i1;
    float *ex;
    float *ey;
    float *et;
    float *u;
    float *v;
    float *u_next;
    float *v_next;
    float *gt_u;
    float *gt_v;
    int32_t *q_uv;
} HSContext;

void hs_generate_sequence(HSContext *ctx, uint32_t variant);
void hs_compute_derivatives_simd(HSContext *ctx);
void hs_solve_simd(HSContext *ctx, float alpha, int iterations);
uint64_t hs_evaluate_and_hash(HSContext *ctx);

#endif /* HORN_SCHUNCK_FLOW_H */
