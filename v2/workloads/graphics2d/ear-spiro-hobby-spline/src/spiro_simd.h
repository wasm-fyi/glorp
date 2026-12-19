#ifndef SPIRO_SIMD_H
#define SPIRO_SIMD_H

#include <stdint.h>

void spiro_integrate_simd(const double *ks, double *out_x, double *out_y);
double spiro_eval_cubic_energy_simd(
    double x0, double y0, double x1, double y1,
    double x2, double y2, double x3, double y3,
    double *out_len, uint32_t *out_qhash
);
double spiro_hypot(double x, double y);
double spiro_atan2(double y, double x);
double spiro_sin(double x);
double spiro_cos(double x);
double spiro_fabs(double x);
double spiro_sqrt(double x);
double spiro_fmod(double x, double y);

#endif
