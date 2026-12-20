module compensated;

import types;

extern (C) @nogc nothrow:

struct TwoVal {
    double hi;
    double lo;
}

pragma(inline, true)
TwoVal twoSum(double a, double b) {
    double s = a + b;
    double bb = s - a;
    double e = (a - (s - bb)) + (b - bb);
    return TwoVal(s, e);
}

pragma(inline, true)
TwoVal twoProd(double a, double b) {
    // Veltkamp splitting for portable exact TwoProd without requiring FMA
    enum double SPLIT = 134217729.0; // 2^27 + 1
    double p = a * b;
    double ca = SPLIT * a;
    double a_hi = ca - (ca - a);
    double a_lo = a - a_hi;
    double cb = SPLIT * b;
    double b_hi = cb - (cb - b);
    double b_lo = b - b_hi;
    double err = ((a_hi * b_hi - p) + a_hi * b_lo + a_lo * b_hi) + a_lo * b_lo;
    return TwoVal(p, err);
}

/// Computes compensated residual r_i = b_i - sum_j A_{i,j} * x_j in double-double precision.
void computeResidualCompensated(
    const(double)* a,
    const(double)* x,
    const(double)* b,
    double* r,
    size_t n
) {
    for (size_t i = 0; i < n; i++) {
        double sum_hi = b[i];
        double sum_lo = 0.0;
        const(double)* row = a + i * n;
        for (size_t j = 0; j < n; j++) {
            TwoVal prod = twoProd(-row[j], x[j]);
            TwoVal s1 = twoSum(sum_hi, prod.hi);
            sum_hi = s1.hi;
            sum_lo += s1.lo + prod.lo;
        }
        r[i] = sum_hi + sum_lo;
    }
}

/// Computes b = A * x_true in compensated precision so reference solution is accurate to < 1e-16.
void matVecCompensated(
    const(double)* a,
    const(double)* x,
    double* b,
    size_t n
) {
    for (size_t i = 0; i < n; i++) {
        double sum_hi = 0.0;
        double sum_lo = 0.0;
        const(double)* row = a + i * n;
        for (size_t j = 0; j < n; j++) {
            TwoVal prod = twoProd(row[j], x[j]);
            TwoVal s1 = twoSum(sum_hi, prod.hi);
            sum_hi = s1.hi;
            sum_lo += s1.lo + prod.lo;
        }
        b[i] = sum_hi + sum_lo;
    }
}
