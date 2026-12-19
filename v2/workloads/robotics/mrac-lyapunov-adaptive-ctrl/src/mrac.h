#ifndef MRAC_H
#define MRAC_H

#include <stdint.h>

typedef struct {
    /* Plant state [q1, dq1, q2, dq2] */
    float x[4];
    /* Reference model state [qm1, dqm1, qm2, dqm2] */
    float xm[4];
    /* Adaptive feedback gain Kx (4x2 -> 8 floats) */
    float kx[8];
    /* Adaptive feedforward gain Kr (2x2 -> 4 floats) */
    float kr[4];
    /* Adaptive nonlinear uncertainty weights Theta_hat (4x2 -> 8 floats) */
    float theta[8];
} MracState;

typedef struct {
    float err_norm;
    float u_norm;
} MracStepMetrics;

void mrac_init(MracState *s);
MracStepMetrics mrac_step(MracState *s, float r1, float r2, float payload_kg, float dt);

#endif /* MRAC_H */
