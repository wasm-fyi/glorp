module bspline;

import types;

extern (C) {
    float rt_siluf(float x);
    float rt_dot_f32(const(float)* a, const(float)* b, size_t n);
}

void buildUniformExtendedKnots(float* knots, size_t g, float lo, float hi) {
    float h = (hi - lo) / cast(float)g;
    size_t total = g + 2 * SPLINE_ORDER + 1;
    for (size_t i = 0; i < total; i++) {
        int idx = cast(int)i - cast(int)SPLINE_ORDER;
        knots[i] = lo + cast(float)idx * h;
    }
}

/// Evaluates all `num_basis = g + k` B-spline basis functions of order `k = 3`
/// at scalar point `x` using Cox-de Boor triangular recurrence.
void evalBsplineBasis(const(float)* knots, size_t g, float x, float* basis_out) {
    size_t num_basis = g + SPLINE_ORDER;
    float[MAX_KNOTS] n_buf;
    for (size_t i = 0; i < MAX_KNOTS; i++) n_buf[i] = 0.0f;

    float lo = knots[SPLINE_ORDER];
    float hi = knots[SPLINE_ORDER + g];
    float xc = x;
    if (xc < lo) xc = lo;
    if (xc > hi) xc = hi;

    size_t m0 = g + 2 * SPLINE_ORDER;
    for (size_t i = 0; i < m0; i++) {
        bool in_span = (xc >= knots[i] && xc < knots[i + 1]);
        if (i == SPLINE_ORDER + g - 1 && xc == hi) {
            in_span = true;
        }
        n_buf[i] = in_span ? 1.0f : 0.0f;
    }

    for (size_t k = 1; k <= SPLINE_ORDER; k++) {
        size_t limit = m0 - k;
        for (size_t i = 0; i < limit; i++) {
            float d1 = knots[i + k] - knots[i];
            float d2 = knots[i + k + 1] - knots[i + 1];
            float t1 = (d1 > 1e-12f) ? ((xc - knots[i]) / d1) * n_buf[i] : 0.0f;
            float t2 = (d2 > 1e-12f) ? ((knots[i + k + 1] - xc) / d2) * n_buf[i + 1] : 0.0f;
            n_buf[i] = t1 + t2;
        }
    }

    for (size_t m = 0; m < num_basis; m++) {
        basis_out[m] = n_buf[m];
    }
}
