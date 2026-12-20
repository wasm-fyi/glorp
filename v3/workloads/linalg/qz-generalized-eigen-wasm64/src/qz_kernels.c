#include "qz_types.h"

/* Overflow-safe Givens rotation: [c  s; -s  c] * [a; b] = [r; 0] */
QzGivens qz_givens(double a, double b) {
    QzGivens g;
    double absa = fabs(a);
    double absb = fabs(b);
    if (absb == 0.0) {
        g.c = (a >= 0.0) ? 1.0 : -1.0;
        g.s = 0.0;
        g.r = absa;
    } else if (absa == 0.0) {
        g.c = 0.0;
        g.s = (b >= 0.0) ? 1.0 : -1.0;
        g.r = absb;
    } else if (absa >= absb) {
        double t = b / a;
        double u = sqrt(1.0 + t * t);
        if (a < 0.0) u = -u;
        g.c = 1.0 / u;
        g.s = t * g.c;
        g.r = a * u;
    } else {
        double t = a / b;
        double u = sqrt(1.0 + t * t);
        if (b < 0.0) u = -u;
        g.s = 1.0 / u;
        g.c = t * g.s;
        g.r = b * u;
    }
    return g;
}

/* Apply Givens rotation on rows (r1, r2) from left:
 * [r1'] =  c * [r1] + s * [r2]
 * [r2'] = -s * [r1] + c * [r2]
 * Vectorized with f64x2 SIMD along contiguous row columns [col_start, col_end). */
void qz_apply_givens_left(double *M, int n, int r1, int r2, int col_start, int col_end, double c, double s) {
    double *p1 = M + (size_t)r1 * (size_t)n;
    double *p2 = M + (size_t)r2 * (size_t)n;
    v128_t vc = wasm_f64x2_splat(c);
    v128_t vs = wasm_f64x2_splat(s);
    int j = col_start;
    for (; j + 1 < col_end; j += 2) {
        v128_t x1 = wasm_v128_load(p1 + j);
        v128_t x2 = wasm_v128_load(p2 + j);
        v128_t y1 = wasm_f64x2_add(wasm_f64x2_mul(vc, x1), wasm_f64x2_mul(vs, x2));
        v128_t y2 = wasm_f64x2_sub(wasm_f64x2_mul(vc, x2), wasm_f64x2_mul(vs, x1));
        wasm_v128_store(p1 + j, y1);
        wasm_v128_store(p2 + j, y2);
    }
    if (j < col_end) {
        double x1 = p1[j];
        double x2 = p2[j];
        p1[j] = c * x1 + s * x2;
        p2[j] = -s * x1 + c * x2;
    }
}

/* Apply Givens rotation on columns (c1, c2) from right:
 * M[:, c1]' =  c * M[:, c1] + s * M[:, c2]
 * M[:, c2]' = -s * M[:, c1] + c * M[:, c2] */
void qz_apply_givens_right(double *M, int n, int c1, int c2, int row_start, int row_end, double c, double s) {
    for (int i = row_start; i < row_end; i++) {
        double *row = M + (size_t)i * (size_t)n;
        double x1 = row[c1];
        double x2 = row[c2];
        row[c1] = c * x1 + s * x2;
        row[c2] = -s * x1 + c * x2;
    }
}

/* Generate 3-element Householder reflector H = I - tau * [1, v1, v2]^T * [1, v1, v2]
 * such that H * [x0, x1, x2]^T = [alpha, 0, 0]^T. */
bool qz_house3_gen(double x0, double x1, double x2, double *v1, double *v2, double *tau) {
    double scale = fabs(x0) + fabs(x1) + fabs(x2);
    if (scale < 1e-300) {
        *v1 = 0.0;
        *v2 = 0.0;
        *tau = 0.0;
        return false;
    }
    double sx0 = x0 / scale;
    double sx1 = x1 / scale;
    double sx2 = x2 / scale;
    double tail_sq = sx1 * sx1 + sx2 * sx2;
    if (tail_sq < 1e-30) {
        *v1 = 0.0;
        *v2 = 0.0;
        *tau = 0.0;
        return false;
    }
    double norm = sqrt(sx0 * sx0 + tail_sq);
    double v0 = (sx0 >= 0.0) ? (sx0 + norm) : (sx0 - norm);
    double u1 = sx1 / v0;
    double u2 = sx2 / v0;
    *v1 = u1;
    *v2 = u2;
    *tau = 2.0 / (1.0 + u1 * u1 + u2 * u2);
    return true;
}

/* Apply 3-row Householder reflector from left to M[r0..r0+2, col_start..col_end) using f64x2 SIMD */
void qz_apply_house3_left(double *M, int n, int r0, int col_start, int col_end, double v1, double v2, double tau) {
    if (tau == 0.0) return;
    double *p0 = M + (size_t)r0 * (size_t)n;
    double *p1 = M + (size_t)(r0 + 1) * (size_t)n;
    double *p2 = M + (size_t)(r0 + 2) * (size_t)n;

    v128_t vv1 = wasm_f64x2_splat(v1);
    v128_t vv2 = wasm_f64x2_splat(v2);
    v128_t vtau = wasm_f64x2_splat(tau);
    int j = col_start;
    for (; j + 1 < col_end; j += 2) {
        v128_t x0 = wasm_v128_load(p0 + j);
        v128_t x1 = wasm_v128_load(p1 + j);
        v128_t x2 = wasm_v128_load(p2 + j);
        v128_t dot = wasm_f64x2_add(x0, wasm_f64x2_add(wasm_f64x2_mul(vv1, x1), wasm_f64x2_mul(vv2, x2)));
        v128_t w = wasm_f64x2_mul(vtau, dot);
        wasm_v128_store(p0 + j, wasm_f64x2_sub(x0, w));
        wasm_v128_store(p1 + j, wasm_f64x2_sub(x1, wasm_f64x2_mul(w, vv1)));
        wasm_v128_store(p2 + j, wasm_f64x2_sub(x2, wasm_f64x2_mul(w, vv2)));
    }
    if (j < col_end) {
        double x0 = p0[j], x1 = p1[j], x2 = p2[j];
        double w = tau * (x0 + v1 * x1 + v2 * x2);
        p0[j] = x0 - w;
        p1[j] = x1 - w * v1;
        p2[j] = x2 - w * v2;
    }
}

/* Apply 3-col Householder reflector from right to M[row_start..row_end, c0..c0+2] */
void qz_apply_house3_right(double *M, int n, int c0, int row_start, int row_end, double v1, double v2, double tau) {
    if (tau == 0.0) return;
    for (int i = row_start; i < row_end; i++) {
        double *row = M + (size_t)i * (size_t)n;
        double x0 = row[c0];
        double x1 = row[c0 + 1];
        double x2 = row[c0 + 2];
        double w = tau * (x0 + v1 * x1 + v2 * x2);
        row[c0]     = x0 - w;
        row[c0 + 1] = x1 - w * v1;
        row[c0 + 2] = x2 - w * v2;
    }
}

void qz_mat_eye(double *M, int n) {
    memset(M, 0, (size_t)n * (size_t)n * sizeof(double));
    for (int i = 0; i < n; i++) {
        QZ_AT(M, n, i, i) = 1.0;
    }
}

void qz_dgemm_simd(double *C, const double *A, const double *B, int n) {
    memset(C, 0, (size_t)n * (size_t)n * sizeof(double));
    int n2 = n & ~1;
    for (int i = 0; i < n; i++) {
        double *c_row = C + (size_t)i * (size_t)n;
        const double *a_row = A + (size_t)i * (size_t)n;
        for (int k = 0; k < n; k++) {
            double aik = a_row[k];
            if (aik == 0.0) continue;
            v128_t va = wasm_f64x2_splat(aik);
            const double *b_row = B + (size_t)k * (size_t)n;
            int j = 0;
            for (; j < n2; j += 2) {
                v128_t vc = wasm_v128_load(c_row + j);
                v128_t vb = wasm_v128_load(b_row + j);
                wasm_v128_store(c_row + j, wasm_f64x2_add(vc, wasm_f64x2_mul(va, vb)));
            }
            if (j < n) {
                c_row[j] += aik * b_row[j];
            }
        }
    }
}

void qz_dgemm_tn_simd(double *C, const double *A, const double *B, int n) {
    memset(C, 0, (size_t)n * (size_t)n * sizeof(double));
    int n2 = n & ~1;
    for (int k = 0; k < n; k++) {
        const double *a_row = A + (size_t)k * (size_t)n;
        const double *b_row = B + (size_t)k * (size_t)n;
        for (int i = 0; i < n; i++) {
            double aki = a_row[i];
            if (aki == 0.0) continue;
            v128_t va = wasm_f64x2_splat(aki);
            double *c_row = C + (size_t)i * (size_t)n;
            int j = 0;
            for (; j < n2; j += 2) {
                v128_t vc = wasm_v128_load(c_row + j);
                v128_t vb = wasm_v128_load(b_row + j);
                wasm_v128_store(c_row + j, wasm_f64x2_add(vc, wasm_f64x2_mul(va, vb)));
            }
            if (j < n) {
                c_row[j] += aki * b_row[j];
            }
        }
    }
}

double qz_frobenius_norm(const double *M, int n) {
    size_t total = (size_t)n * (size_t)n;
    v128_t acc = wasm_f64x2_splat(0.0);
    size_t i = 0;
    for (; i + 1 < total; i += 2) {
        v128_t v = wasm_v128_load(M + i);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(v, v));
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    if (i < total) sum += M[i] * M[i];
    return sqrt(sum);
}

double qz_frobenius_diff(const double *A, const double *B, int n) {
    size_t total = (size_t)n * (size_t)n;
    v128_t acc = wasm_f64x2_splat(0.0);
    size_t i = 0;
    for (; i + 1 < total; i += 2) {
        v128_t d = wasm_f64x2_sub(wasm_v128_load(A + i), wasm_v128_load(B + i));
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(d, d));
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    if (i < total) {
        double d = A[i] - B[i];
        sum += d * d;
    }
    return sqrt(sum);
}

double qz_ortho_error(const double *U, int n) {
    double *gram = (double *)glorp_malloc((size_t)n * (size_t)n * sizeof(double));
    qz_dgemm_tn_simd(gram, U, U, n);
    for (int i = 0; i < n; i++) {
        QZ_AT(gram, n, i, i) -= 1.0;
    }
    return qz_frobenius_norm(gram, n);
}

/* Verifies || Q^T * Orig * Z - Schur ||_F */
double qz_schur_equiv_error(const double *Orig, const double *Q, const double *Z, const double *Schur, int n) {
    double *tmp = (double *)glorp_malloc((size_t)n * (size_t)n * sizeof(double));
    double *lhs = (double *)glorp_malloc((size_t)n * (size_t)n * sizeof(double));
    qz_dgemm_simd(tmp, Orig, Z, n);
    qz_dgemm_tn_simd(lhs, Q, tmp, n);
    return qz_frobenius_diff(lhs, Schur, n);
}
