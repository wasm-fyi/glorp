#include "linalg.h"
#include <math.h>

void mat_zero(double *A, int rows, int cols) {
    int total = rows * cols;
    for (int i = 0; i < total; i++) A[i] = 0.0;
}

void mat_eye(double *A, int n) {
    mat_zero(A, n, n);
    for (int i = 0; i < n; i++) A[i * n + i] = 1.0;
}

void mat_mul(const double *A, const double *B, double *C, int m, int k, int n) {
    for (int i = 0; i < m; i++) {
        for (int j = 0; j < n; j++) {
            double s = 0.0;
            for (int p = 0; p < k; p++) {
                s += A[i * k + p] * B[p * n + j];
            }
            C[i * n + j] = s;
        }
    }
}

void mat_mul_atb(const double *A, const double *B, double *C, int m, int k, int n) {
    // A is m x k, A^T is k x m, B is m x n -> C is k x n
    for (int i = 0; i < k; i++) {
        for (int j = 0; j < n; j++) {
            double s = 0.0;
            for (int p = 0; p < m; p++) {
                s += A[p * k + i] * B[p * n + j];
            }
            C[i * n + j] = s;
        }
    }
}

void mat_mul_abt(const double *A, const double *B, double *C, int m, int k, int n) {
    // A is m x k, B is n x k, B^T is k x n -> C is m x n
    for (int i = 0; i < m; i++) {
        for (int j = 0; j < n; j++) {
            double s = 0.0;
            for (int p = 0; p < k; p++) {
                s += A[i * k + p] * B[j * k + p];
            }
            C[i * n + j] = s;
        }
    }
}

bool solve_linear(int n, const double *A_in, const double *b_in, double *x_out) {
    double M[12 * 13];
    if (n <= 0 || n > 12) return false;
    for (int r = 0; r < n; r++) {
        for (int c = 0; c < n; c++) M[r * (n + 1) + c] = A_in[r * n + c];
        M[r * (n + 1) + n] = b_in[r];
    }

    for (int col = 0; col < n; col++) {
        int piv = col;
        double best = fabs(M[col * (n + 1) + col]);
        for (int r = col + 1; r < n; r++) {
            double v = fabs(M[r * (n + 1) + col]);
            if (v > best) {
                best = v;
                piv = r;
            }
        }
        if (best < 1e-13) return false;
        if (piv != col) {
            for (int c = col; c <= n; c++) {
                double tmp = M[col * (n + 1) + c];
                M[col * (n + 1) + c] = M[piv * (n + 1) + c];
                M[piv * (n + 1) + c] = tmp;
            }
        }
        double inv_piv = 1.0 / M[col * (n + 1) + col];
        for (int c = col; c <= n; c++) M[col * (n + 1) + c] *= inv_piv;
        for (int r = 0; r < n; r++) {
            if (r == col) continue;
            double f = M[r * (n + 1) + col];
            if (f == 0.0) continue;
            for (int c = col; c <= n; c++) {
                M[r * (n + 1) + c] -= f * M[col * (n + 1) + c];
            }
        }
    }

    for (int r = 0; r < n; r++) x_out[r] = M[r * (n + 1) + n];
    return true;
}

bool invert_matrix(int n, const double *A_in, double *A_inv) {
    double M[12 * 24];
    if (n <= 0 || n > 12) return false;
    int stride = 2 * n;
    for (int r = 0; r < n; r++) {
        for (int c = 0; c < n; c++) {
            M[r * stride + c] = A_in[r * n + c];
            M[r * stride + n + c] = (r == c) ? 1.0 : 0.0;
        }
    }

    for (int col = 0; col < n; col++) {
        int piv = col;
        double best = fabs(M[col * stride + col]);
        for (int r = col + 1; r < n; r++) {
            double v = fabs(M[r * stride + col]);
            if (v > best) {
                best = v;
                piv = r;
            }
        }
        if (best < 1e-13) return false;
        if (piv != col) {
            for (int c = 0; c < stride; c++) {
                double tmp = M[col * stride + c];
                M[col * stride + c] = M[piv * stride + c];
                M[piv * stride + c] = tmp;
            }
        }
        double inv_piv = 1.0 / M[col * stride + col];
        for (int c = 0; c < stride; c++) M[col * stride + c] *= inv_piv;
        for (int r = 0; r < n; r++) {
            if (r == col) continue;
            double f = M[r * stride + col];
            if (f == 0.0) continue;
            for (int c = 0; c < stride; c++) {
                M[r * stride + c] -= f * M[col * stride + c];
            }
        }
    }

    for (int r = 0; r < n; r++) {
        for (int c = 0; c < n; c++) {
            A_inv[r * n + c] = M[r * stride + n + c];
        }
    }
    return true;
}

void orthonormalize_so3(double R[9]) {
    // Iterative Newton polar decomposition: R_{k+1} = 0.5 * (R_k + R_k^{-T})
    for (int iter = 0; iter < 8; iter++) {
        double R_inv[9];
        if (!invert_matrix(3, R, R_inv)) break;
        for (int r = 0; r < 3; r++) {
            for (int c = 0; c < 3; c++) {
                R[r * 3 + c] = 0.5 * (R[r * 3 + c] + R_inv[c * 3 + r]);
            }
        }
    }
}

void rot_to_rodrigues(const double R[9], double rvec[3]) {
    double tr = R[0] + R[4] + R[8];
    double cos_th = 0.5 * (tr - 1.0);
    if (cos_th > 1.0) cos_th = 1.0;
    if (cos_th < -1.0) cos_th = -1.0;
    double sin_th = sqrt(1.0 - cos_th * cos_th > 0.0 ? 1.0 - cos_th * cos_th : 0.0);
    double theta = atan2(sin_th, cos_th);

    double vx = R[7] - R[5];
    double vy = R[2] - R[6];
    double vz = R[3] - R[1];

    if (theta < 1e-6) {
        rvec[0] = 0.5 * vx;
        rvec[1] = 0.5 * vy;
        rvec[2] = 0.5 * vz;
    } else if (sin_th > 1e-5) {
        double scale = theta / (2.0 * sin_th);
        rvec[0] = vx * scale;
        rvec[1] = vy * scale;
        rvec[2] = vz * scale;
    } else {
        // Near pi: extract axis from diagonal of R + I
        double ax = sqrt((R[0] + 1.0) * 0.5 > 0.0 ? (R[0] + 1.0) * 0.5 : 0.0);
        double ay = sqrt((R[4] + 1.0) * 0.5 > 0.0 ? (R[4] + 1.0) * 0.5 : 0.0);
        double az = sqrt((R[8] + 1.0) * 0.5 > 0.0 ? (R[8] + 1.0) * 0.5 : 0.0);
        if (R[1] < 0.0 && ax > 1e-6) ay = -ay;
        if (R[2] < 0.0 && ax > 1e-6) az = -az;
        rvec[0] = ax * theta;
        rvec[1] = ay * theta;
        rvec[2] = az * theta;
    }
}

void rodrigues_to_rot(const double rvec[3], double R[9]) {
    double theta2 = rvec[0] * rvec[0] + rvec[1] * rvec[1] + rvec[2] * rvec[2];
    if (theta2 < 1e-16) {
        double rx = rvec[0], ry = rvec[1], rz = rvec[2];
        R[0] = 1.0; R[1] = -rz; R[2] = ry;
        R[3] = rz;  R[4] = 1.0; R[5] = -rx;
        R[6] = -ry; R[7] = rx;  R[8] = 1.0;
        return;
    }
    double theta = sqrt(theta2);
    double inv_th = 1.0 / theta;
    double kx = rvec[0] * inv_th;
    double ky = rvec[1] * inv_th;
    double kz = rvec[2] * inv_th;
    double c = cos(theta), s = sin(theta), omc = 1.0 - c;

    R[0] = c + kx * kx * omc;      R[1] = kx * ky * omc - kz * s; R[2] = kx * kz * omc + ky * s;
    R[3] = ky * kx * omc + kz * s; R[4] = c + ky * ky * omc;      R[5] = ky * kz * omc - kx * s;
    R[6] = kz * kx * omc - ky * s; R[7] = kz * ky * omc + kx * s; R[8] = c + kz * kz * omc;
}
