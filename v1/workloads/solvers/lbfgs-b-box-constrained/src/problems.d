module problems;

import math_util;

@nogc nothrow pure:

// 1. Separable quadratic KAT: f(x) = sum 0.5 * c_i * (x_i - target_i)^2
double evalSepQuad(const double* x, double* g, int n, int param) {
    double f = 0.0;
    for (int i = 0; i < n; i++) {
        double c = 1.0 + 0.5 * cast(double)(i % 5);
        double target = (i & 1) == 0 ? 2.5 : -2.5;
        double diff = x[i] - target;
        f += 0.5 * c * diff * diff;
        g[i] = c * diff;
    }
    return f;
}

// 2. Extended Rosenbrock: sum_{k=0}^{n/2-1} [100*(x_{2k+1} - x_{2k}^2)^2 + (1 - x_{2k})^2]
double evalExtRosenbrock(const double* x, double* g, int n, int param) {
    double f = 0.0;
    double scale = 100.0;
    for (int k = 0; k + 1 < n; k += 2) {
        double x0 = x[k];
        double x1 = x[k + 1];
        double t1 = x1 - x0 * x0;
        double t2 = 1.0 - x0;
        f += scale * t1 * t1 + t2 * t2;
        g[k] = -4.0 * scale * x0 * t1 - 2.0 * t2;
        g[k + 1] = 2.0 * scale * t1;
    }
    return f;
}

// 3. 2D Elastic Membrane / Obstacle Problem on grid (side x side = n)
// Minimizes 0.5 * sum ||grad u||^2 - sum load * u_i subject to u_i >= obstacle_i
double evalObstaclePDE(const double* x, double* g, int n, int side) {
    for (int i = 0; i < n; i++) g[i] = 0.0;
    double f = 0.0;
    double h = 1.0 / cast(double)(side + 1);
    double h2 = h * h;

    for (int r = 0; r < side; r++) {
        for (int c = 0; c < side; c++) {
            int idx = r * side + c;
            double u = x[idx];
            double uRight = (c + 1 < side) ? x[idx + 1] : 0.0;
            double uDown = (r + 1 < side) ? x[idx + side] : 0.0;
            double uLeft = (c > 0) ? x[idx - 1] : 0.0;
            double uUp = (r > 0) ? x[idx - side] : 0.0;

            double dx = u - uRight;
            double dy = u - uDown;
            f += 0.5 * (dx * dx + dy * dy);
            if (c == 0) f += 0.5 * (u - uLeft) * (u - uLeft);
            if (r == 0) f += 0.5 * (u - uUp) * (u - uUp);

            double load = (1.5 + 0.8 * dsin(cast(double)(r + 1) * 0.45)) * h2 * 4.0;
            f -= load * u;
            g[idx] = (4.0 * u - uLeft - uRight - uUp - uDown) - load;
        }
    }
    return f;
}

// 4. Broyden Tridiagonal smooth nonlinear system least-squares:
// 0.5 * sum ((3 - 2*x_i)*x_i - x_{i-1} - 2*x_{i+1} + 1)^2
double evalBroydenTridiag(const double* x, double* g, int n, int param) {
    for (int i = 0; i < n; i++) g[i] = 0.0;
    double f = 0.0;
    for (int i = 0; i < n; i++) {
        double xm1 = i > 0 ? x[i - 1] : 0.0;
        double xp1 = i + 1 < n ? x[i + 1] : 0.0;
        double xi = x[i];
        double ri = (3.0 - 2.0 * xi) * xi - xm1 - 2.0 * xp1 + 1.0;
        f += 0.5 * ri * ri;

        double dri_dxi = 3.0 - 4.0 * xi;
        g[i] += ri * dri_dxi;
        if (i > 0) g[i - 1] -= ri;
        if (i + 1 < n) g[i + 1] -= 2.0 * ri;
    }
    return f;
}

// 5. Smooth Regularized Logistic + Quadratic Penalty regression problem
double evalBoxedLogistic(const double* x, double* g, int n, int numSamples) {
    double reg = 0.02;
    double f = 0.0;
    for (int i = 0; i < n; i++) {
        f += 0.5 * reg * x[i] * x[i];
        g[i] = reg * x[i];
    }

    for (int s = 0; s < numSamples; s++) {
        double dot = 0.0;
        for (int i = 0; i < n; i++) {
            double a = dsin(cast(double)((s + 1) * (i + 3)) * 0.17) * 0.5;
            dot += a * x[i];
        }
        double label = ((s * 7 + 3) % 5 < 2) ? 1.0 : -1.0;
        double z = -label * dot;
        double loss = 0.0;
        double sig = 0.0;
        if (z > 20.0) {
            loss = z;
            sig = 1.0;
        } else if (z < -20.0) {
            loss = 0.0;
            sig = 0.0;
        } else {
            double ez = dexp(z);
            loss = (ez > 1.0) ? (z + dexp(-z) * 0.0) : 0.0;
            // Exact log(1 + exp(z)) via log1p-free stable form:
            // use Newton-accurate softplus or integral:
            // For |z| <= 20, compute ln(1 + ez) cleanly via series of (ez/(1+ez)) or ln helper:
            double t = (z >= 0.0) ? (1.0 + dexp(-z)) : (1.0 + ez);
            // ln(t) where t in [1, 2]: ln(t) = 2 * sum ((t-1)/(t+1))^(2k+1)/(2k+1)
            double u = (t - 1.0) / (t + 1.0);
            double u2 = u * u;
            double term = u;
            double lnT = 0.0;
            for (int k = 0; k < 10; k++) {
                lnT += term / cast(double)(2 * k + 1);
                term *= u2;
            }
            lnT *= 2.0;
            loss = (z >= 0.0) ? (z + lnT) : lnT;
            sig = ez / (1.0 + ez);
        }
        f += loss / cast(double)numSamples;
        double coeff = (-label * sig) / cast(double)numSamples;
        for (int i = 0; i < n; i++) {
            double a = dsin(cast(double)((s + 1) * (i + 3)) * 0.17) * 0.5;
            g[i] += coeff * a;
        }
    }
    return f;
}

// 6. Trigonometric smooth function: sum (n - sum cos(x_j) + i*(1 - cos(x_i)) - sin(x_i))^2
double evalTrigonometric(const double* x, double* g, int n, int param) {
    double sumCos = 0.0;
    double[MAX_N] cx;
    double[MAX_N] sx;
    for (int i = 0; i < n; i++) {
        cx[i] = dcos(x[i]);
        sx[i] = dsin(x[i]);
        sumCos += cx[i];
    }

    double f = 0.0;
    double sumR = 0.0;
    double[MAX_N] r;
    for (int i = 0; i < n; i++) {
        double fi = cast(double)n - sumCos + cast(double)(i + 1) * (1.0 - cx[i]) - sx[i];
        r[i] = fi;
        sumR += fi;
        f += fi * fi;
    }
    for (int j = 0; j < n; j++) {
        // d/dx_j (r_i) = sin(x_j) for i != j; and for i==j: sin(x_j) + (j+1)*sin(x_j) - cos(x_j)
        g[j] = 2.0 * (sumR * sx[j] + r[j] * (cast(double)(j + 1) * sx[j] - cx[j]));
    }
    return f;
}

private enum int MAX_N = 128;
