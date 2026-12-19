#ifndef LINALG_H
#define LINALG_H

#include <stdbool.h>
#include <stdint.h>

void mat_zero(double *A, int rows, int cols);
void mat_eye(double *A, int n);
void mat_mul(const double *A, const double *B, double *C, int m, int k, int n);
void mat_mul_atb(const double *A, const double *B, double *C, int m, int k, int n);
void mat_mul_abt(const double *A, const double *B, double *C, int m, int k, int n);
bool solve_linear(int n, const double *A_in, const double *b_in, double *x_out);
bool invert_matrix(int n, const double *A_in, double *A_inv);
void orthonormalize_so3(double R[9]);
void rot_to_rodrigues(const double R[9], double rvec[3]);
void rodrigues_to_rot(const double rvec[3], double R[9]);

#endif
