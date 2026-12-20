#ifndef LINALG_SIMD_HPP
#define LINALG_SIMD_HPP

#include <stddef.h>
#include <stdint.h>

namespace glorp::bl {

struct Matrix {
    int rows;
    int cols;
    double *data;

    static Matrix create(int r, int c);
    static Matrix identity(int n);

    double &at(int r, int c) { return data[r * cols + c]; }
    double at(int r, int c) const { return data[r * cols + c]; }
    void zero();
    Matrix transpose() const;
};

void mat_vec_mul(const Matrix &A, const double *x, double *y);
void mat_mul(const Matrix &A, const Matrix &B, Matrix &C);
void mat_mul_transB(const Matrix &A, const Matrix &B, Matrix &C);
double vec_dot(const double *a, const double *b, int n);

bool cholesky_decompose(const Matrix &A, Matrix &L);
void cholesky_solve_vec(const Matrix &L, const double *b, double *x);
bool cholesky_invert_spd(const Matrix &A, Matrix &A_inv);

} // namespace glorp::bl

#endif
