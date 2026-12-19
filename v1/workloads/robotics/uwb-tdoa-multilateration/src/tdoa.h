#ifndef TDOA_H
#define TDOA_H

#include <stdint.h>

#define MAX_ANCHORS 12
#define SPEED_OF_LIGHT 299792458.0

typedef struct {
    double x;
    double y;
    double z;
    double clock_bias_m;
} UwbAnchor;

typedef struct {
    int count;
    UwbAnchor anchors[MAX_ANCHORS];
} AnchorTable;

typedef struct {
    double x;
    double y;
    double z;
    double clock_range_m; /* b = ||p - A_ref|| when r_0 = 0 */
    double rms_residual_m;
    int iterations;
    int valid;
} TdoaSolution;

int solve_linear_4x4(double A[4][4], const double b[4], double x[4]);
int bancroft_init_tdoa(const AnchorTable *table, const double *ranges_m, const int idx4[4], TdoaSolution *out);
int gauss_newton_tdoa(const AnchorTable *table, const double *ranges_m, double huber_k, TdoaSolution *state);

#endif
