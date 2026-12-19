module spline;

import qmath;

extern(C) @nogc nothrow:

enum size_t MAX_PILLARS = 24;

/// Monotone Fritsch-Carlson / Hyman-filtered cubic Hermite spline over
/// (t_i, y_i = ln P(t_i)) with y_0 = 0 at t_0 = 0.
struct LogDfSpline {
    size_t n;
    double[MAX_PILLARS] t;
    double[MAX_PILLARS] y; // ln P(t_i)
    double[MAX_PILLARS] d; // derivative dy/dt at knots (negative instantaneous forward)
}

void spline_build(LogDfSpline* s, size_t count, const(double)* times, const(double)* log_dfs) {
    s.n = count;
    for (size_t i = 0; i < count; i++) {
        s.t[i] = times[i];
        s.y[i] = log_dfs[i];
        s.d[i] = 0.0;
    }
    if (count < 2) return;

    double[MAX_PILLARS] h;
    double[MAX_PILLARS] sec;
    for (size_t i = 0; i + 1 < count; i++) {
        h[i] = s.t[i + 1] - s.t[i];
        if (h[i] < 1e-12) h[i] = 1e-12;
        sec[i] = (s.y[i + 1] - s.y[i]) / h[i];
    }

    if (count == 2) {
        s.d[0] = sec[0];
        s.d[1] = sec[0];
        return;
    }

    // Interior tangent estimates using harmonic/weighted Catmull-Rom
    for (size_t i = 1; i + 1 < count; i++) {
        double s0 = sec[i - 1];
        double s1 = sec[i];
        if (s0 * s1 <= 0.0) {
            s.d[i] = 0.0;
        } else {
            double w1 = 2.0 * h[i] + h[i - 1];
            double w2 = h[i] + 2.0 * h[i - 1];
            s.d[i] = (w1 + w2) / (w1 / s0 + w2 / s1);
        }
    }

    // Endpoint one-sided three-point derivatives clamped to preserve monotonicity
    s.d[0] = ((2.0 * h[0] + h[1]) * sec[0] - h[0] * sec[1]) / (h[0] + h[1]);
    if (s.d[0] * sec[0] <= 0.0) {
        s.d[0] = 0.0;
    } else if (q_fabs(s.d[0]) > 3.0 * q_fabs(sec[0])) {
        s.d[0] = 3.0 * sec[0];
    }

    size_t k = count - 1;
    s.d[k] = ((2.0 * h[k - 1] + h[k - 2]) * sec[k - 1] - h[k - 1] * sec[k - 2]) / (h[k - 1] + h[k - 2]);
    if (s.d[k] * sec[k - 1] <= 0.0) {
        s.d[k] = 0.0;
    } else if (q_fabs(s.d[k]) > 3.0 * q_fabs(sec[k - 1])) {
        s.d[k] = 3.0 * sec[k - 1];
    }

    // Fritsch-Carlson overshoot limiter on each segment: alpha^2 + beta^2 <= 9
    for (size_t i = 0; i + 1 < count; i++) {
        if (q_fabs(sec[i]) < 1e-15) {
            s.d[i] = 0.0;
            s.d[i + 1] = 0.0;
        } else {
            double alpha = s.d[i] / sec[i];
            double beta = s.d[i + 1] / sec[i];
            double r2 = alpha * alpha + beta * beta;
            if (r2 > 9.0) {
                double tau = 3.0 / q_sqrt(r2);
                s.d[i] = tau * alpha * sec[i];
                s.d[i + 1] = tau * beta * sec[i];
            }
        }
    }
}

double spline_eval_y(const(LogDfSpline)* s, double tq, double* dy_dt_out) {
    if (s.n == 0) {
        if (dy_dt_out !is null) *dy_dt_out = 0.0;
        return 0.0;
    }
    if (tq <= s.t[0]) {
        if (dy_dt_out !is null) *dy_dt_out = s.d[0];
        return s.y[0] + s.d[0] * (tq - s.t[0]);
    }
    size_t last = s.n - 1;
    if (tq >= s.t[last]) {
        // Flat instantaneous forward rate extrapolation beyond last pillar
        if (dy_dt_out !is null) *dy_dt_out = s.d[last];
        return s.y[last] + s.d[last] * (tq - s.t[last]);
    }

    // Binary search interval [i, i+1]
    size_t lo = 0;
    size_t hi = last;
    while (lo + 1 < hi) {
        size_t mid = (lo + hi) >> 1;
        if (s.t[mid] <= tq) lo = mid; else hi = mid;
    }

    double h = s.t[lo + 1] - s.t[lo];
    double u = (tq - s.t[lo]) / h;
    double u2 = u * u;
    double u3 = u2 * u;

    double h00 = 2.0 * u3 - 3.0 * u2 + 1.0;
    double h10 = u3 - 2.0 * u2 + u;
    double h01 = -2.0 * u3 + 3.0 * u2;
    double h11 = u3 - u2;

    if (dy_dt_out !is null) {
        double dh00 = 6.0 * (u2 - u);
        double dh10 = 3.0 * u2 - 4.0 * u + 1.0;
        double dh01 = 6.0 * (u - u2);
        double dh11 = 3.0 * u2 - 2.0 * u;
        *dy_dt_out = (dh00 * s.y[lo] + dh01 * s.y[lo + 1]) / h + (dh10 * s.d[lo] + dh11 * s.d[lo + 1]);
    }

    return h00 * s.y[lo] + h10 * h * s.d[lo] + h01 * s.y[lo + 1] + h11 * h * s.d[lo + 1];
}

double curve_df(const(LogDfSpline)* s, double tq) {
    return q_exp(spline_eval_y(s, tq, null));
}

double curve_zero_rate(const(LogDfSpline)* s, double tq) {
    if (tq <= 1e-9) return -s.d[0];
    return -spline_eval_y(s, tq, null) / tq;
}

double curve_inst_fwd(const(LogDfSpline)* s, double tq) {
    double dydt = 0.0;
    spline_eval_y(s, tq, &dydt);
    return -dydt;
}
