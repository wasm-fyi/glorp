module toeplitz;

const usz MAX_ORDER = 256;

struct LevinsonWorkspace {
    double[MAX_ORDER + 1] r;
    double[MAX_ORDER + 1] a;
    double[MAX_ORDER + 1] a_prev;
    double[MAX_ORDER + 1] refl;
    double[MAX_ORDER] b;
    double[MAX_ORDER] x;
    double[MAX_ORDER] y;
    double[MAX_ORDER] fir;
}

fn double abs_d(double v) {
    return v < 0.0 ? -v : v;
}

fn double sqrt_nr(double x) {
    if (x <= 0.0) return 0.0;
    double scale = 1.0;
    while (x < 0.25) {
        x *= 4.0;
        scale *= 0.5;
    }
    while (x > 4.0) {
        x *= 0.25;
        scale *= 2.0;
    }
    double g = 0.5 * (1.0 + x);
    for (int i = 0; i < 8; i++) {
        g = 0.5 * (g + x / g);
    }
    return g * scale;
}

/// Solves Yule-Walker AR(p) system: T_p * a[1..p] = -r[1..p] in O(p^2) time.
/// Outputs AR coefficients a[1..p], reflection coefficients refl[1..p],
/// and final prediction error variance *err_out. Returns false if non-SPD.
fn bool levinson_durbin_yw(LevinsonWorkspace* ws, usz p, double* err_out) {
    if (p == 0 || p > MAX_ORDER || ws.r[0] <= 0.0) return false;

    double err = ws.r[0];
    for (usz m = 1; m <= p; m++) {
        double sum = ws.r[m];
        for (usz j = 1; j < m; j++) {
            sum += ws.a[j] * ws.r[m - j];
        }
        double k_m = -sum / err;
        if (abs_d(k_m) >= 1.0) return false;

        ws.refl[m] = k_m;
        for (usz j = 1; j < m; j++) {
            ws.a_prev[j] = ws.a[j];
        }
        ws.a[m] = k_m;
        for (usz j = 1; j < m; j++) {
            ws.a[j] = ws.a_prev[j] + k_m * ws.a_prev[m - j];
        }

        err *= (1.0 - k_m * k_m);
        if (err <= 0.0) return false;
    }
    *err_out = err;
    return true;
}

/// Solves general symmetric positive-definite Toeplitz system T_n * x = b
/// in O(n^2) time using combined Levinson recursion.
fn bool levinson_solve(LevinsonWorkspace* ws, usz n) {
    if (n == 0 || n > MAX_ORDER || ws.r[0] <= 0.0) return false;

    double err = ws.r[0];
    ws.x[0] = ws.b[0] / ws.r[0];

    for (usz m = 1; m < n; m++) {
        // Advance Yule-Walker order from m-1 to m
        double sum_yw = ws.r[m];
        for (usz j = 1; j < m; j++) {
            sum_yw += ws.a[j] * ws.r[m - j];
        }
        double k_m = -sum_yw / err;
        if (abs_d(k_m) >= 1.0) return false;

        ws.refl[m] = k_m;
        for (usz j = 1; j < m; j++) {
            ws.a_prev[j] = ws.a[j];
        }
        ws.a[m] = k_m;
        for (usz j = 1; j < m; j++) {
            ws.a[j] = ws.a_prev[j] + k_m * ws.a_prev[m - j];
        }
        err *= (1.0 - k_m * k_m);
        if (err <= 0.0) return false;

        // Extend general RHS solution from size m to m+1
        double dot_rx = 0.0;
        for (usz j = 0; j < m; j++) {
            dot_rx += ws.r[m - j] * ws.x[j];
        }
        double mu = (ws.b[m] - dot_rx) / err;
        for (usz j = 0; j < m; j++) {
            ws.x[j] += mu * ws.a[m - j];
        }
        ws.x[m] = mu;
    }
    return true;
}

/// Computes y = T_n * x and returns relative residual ||T_n*x - b||_2 / ||b||_2.
fn double toeplitz_relative_residual(LevinsonWorkspace* ws, usz n) {
    double err2 = 0.0;
    double b2 = 0.0;
    for (usz i = 0; i < n; i++) {
        double sum = 0.0;
        for (usz j = 0; j < n; j++) {
            usz lag = i >= j ? (i - j) : (j - i);
            sum += ws.r[lag] * ws.x[j];
        }
        ws.y[i] = sum;
        double diff = sum - ws.b[i];
        err2 += diff * diff;
        b2 += ws.b[i] * ws.b[i];
    }
    return sqrt_nr(err2 / (b2 > 0.0 ? b2 : 1.0));
}

/// Verifies Yule-Walker residual ||T_p * a[1..p] + r[1..p]||_2 / ||r[1..p]||_2.
fn double yw_relative_residual(LevinsonWorkspace* ws, usz p) {
    double err2 = 0.0;
    double r2 = 0.0;
    for (usz i = 0; i < p; i++) {
        double sum = 0.0;
        for (usz j = 0; j < p; j++) {
            usz lag = i >= j ? (i - j) : (j - i);
            sum += ws.r[lag] * ws.a[j + 1];
        }
        double diff = sum + ws.r[i + 1];
        err2 += diff * diff;
        r2 += ws.r[i + 1] * ws.r[i + 1];
    }
    return sqrt_nr(err2 / (r2 > 0.0 ? r2 : 1.0));
}
