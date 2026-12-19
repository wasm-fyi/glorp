module lu_f32;

import types;

extern (C) @nogc nothrow:

/// In-place single-precision LU factorization with partial pivoting: P*A = L*U.
/// Returns 1 on success, 0 if singular pivot encountered.
int factorLuF32(const(double)* a64, float* lu, int* piv, size_t n) {
    for (size_t i = 0; i < n * n; i++) {
        lu[i] = cast(float)a64[i];
    }
    for (size_t i = 0; i < n; i++) {
        piv[i] = cast(int)i;
    }

    for (size_t k = 0; k < n; k++) {
        size_t maxRow = k;
        float maxVal = glorp_fabsf(lu[k * n + k]);
        for (size_t i = k + 1; i < n; i++) {
            float v = glorp_fabsf(lu[i * n + k]);
            if (v > maxVal) {
                maxVal = v;
                maxRow = i;
            }
        }
        if (maxVal < 1e-30f) {
            return 0;
        }
        if (maxRow != k) {
            int tmpP = piv[k];
            piv[k] = piv[maxRow];
            piv[maxRow] = tmpP;
            for (size_t j = 0; j < n; j++) {
                float tmp = lu[k * n + j];
                lu[k * n + j] = lu[maxRow * n + j];
                lu[maxRow * n + j] = tmp;
            }
        }

        float invDiag = 1.0f / lu[k * n + k];
        for (size_t i = k + 1; i < n; i++) {
            float mult = lu[i * n + k] * invDiag;
            lu[i * n + k] = mult;
            float* rowI = lu + i * n;
            const(float)* rowK = lu + k * n;
            for (size_t j = k + 1; j < n; j++) {
                rowI[j] -= mult * rowK[j];
            }
        }
    }
    return 1;
}

/// Solves L * U * x = P * b using pre-factored f32 LU and pivot vector.
void solveLuF32(const(float)* lu, const(int)* piv, const(float)* b, float* x, size_t n) {
    // Apply row permutation P * b
    for (size_t i = 0; i < n; i++) {
        x[i] = b[piv[i]];
    }
    // Forward substitution: L * y = P * b (unit diagonal)
    for (size_t i = 0; i < n; i++) {
        float sum = x[i];
        const(float)* row = lu + i * n;
        for (size_t j = 0; j < i; j++) {
            sum -= row[j] * x[j];
        }
        x[i] = sum;
    }
    // Backward substitution: U * x = y
    for (size_t ii = n; ii > 0; ii--) {
        size_t i = ii - 1;
        float sum = x[i];
        const(float)* row = lu + i * n;
        for (size_t j = i + 1; j < n; j++) {
            sum -= row[j] * x[j];
        }
        x[i] = sum / row[i];
    }
}
