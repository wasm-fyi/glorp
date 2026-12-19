module stiff_kinetics;

import math_util;

// Stiff Chemical Kinetics ODE Solvers:
// 1. Robertson autocatalytic stiff ODE (stiffness ratio ~1e11) integrated from t=0 to t=1e4
//    using 2-stage Radau IIA (3rd order, L-stable implicit Runge-Kutta) with coupled 6x6
//    Newton-Raphson iterations, analytical Jacobian, partial-pivoting LU solve, and step control.
// 2. Oregonator Belousov-Zhabotinsky stiff chemical oscillator integrated with adaptive BDF-2
//    implicit multistep solver + Newton-Raphson nonlinear solve.

fn bool solve_linear_nxn(double* a, double* b, int n) {
    // Gaussian elimination with partial pivoting (in-place on a[n*n], b[n])
    for (int col = 0; col < n; col++) {
        int piv = col;
        double max_v = math_util::fabs(a[col * n + col]);
        for (int row = col + 1; row < n; row++) {
            double v = math_util::fabs(a[row * n + col]);
            if (v > max_v) {
                max_v = v;
                piv = row;
            }
        }
        if (max_v < 1e-30) return false;
        if (piv != col) {
            for (int k = col; k < n; k++) {
                double tmp = a[col * n + k];
                a[col * n + k] = a[piv * n + k];
                a[piv * n + k] = tmp;
            }
            double tb = b[col];
            b[col] = b[piv];
            b[piv] = tb;
        }
        double inv_diag = 1.0 / a[col * n + col];
        for (int row = col + 1; row < n; row++) {
            double factor = a[row * n + col] * inv_diag;
            for (int k = col + 1; k < n; k++) {
                a[row * n + k] -= factor * a[col * n + k];
            }
            b[row] -= factor * b[col];
        }
    }
    for (int row = n - 1; row >= 0; row--) {
        double sum = b[row];
        for (int k = row + 1; k < n; k++) {
            sum -= a[row * n + k] * b[k];
        }
        b[row] = sum / a[row * n + row];
    }
    return true;
}

// Robertson system:
//   y0' = -0.04*y0 + 1e4*y1*y2
//   y1' =  0.04*y0 - 1e4*y1*y2 - 3e7*y1^2
//   y2' =  3e7*y1^2
fn void robertson_rhs(double[3]* y, double[3]* f) {
    double y0 = (*y)[0];
    double y1 = (*y)[1];
    double y2 = (*y)[2];
    double r1 = 0.04 * y0;
    double r2 = 1.0e4 * y1 * y2;
    double r3 = 3.0e7 * y1 * y1;
    (*f)[0] = -r1 + r2;
    (*f)[1] =  r1 - r2 - r3;
    (*f)[2] =  r3;
}

fn void robertson_jac(double[3]* y, double[9]* j) {
    double y1 = (*y)[1];
    double y2 = (*y)[2];
    (*j)[0] = -0.04;         (*j)[1] =  1.0e4 * y2;                (*j)[2] =  1.0e4 * y1;
    (*j)[3] =  0.04;         (*j)[4] = -1.0e4 * y2 - 6.0e7 * y1;   (*j)[5] = -1.0e4 * y1;
    (*j)[6] =  0.0;          (*j)[7] =  6.0e7 * y1;                (*j)[8] =  0.0;
}

// 2-stage Radau IIA Butcher tableau:
//   c1 = 1/3, c2 = 1
//   a11 =  5/12, a12 = -1/12
//   a21 =  3/4,  a22 =  1/4
//   stiffly accurate: y_{n+1} = Y2
fn ulong run_robertson_radau() {
    const double A11 =  5.0 / 12.0;
    const double A12 = -1.0 / 12.0;
    const double A21 =  3.0 / 4.0;
    const double A22 =  1.0 / 4.0;

    double[3] y = { 1.0, 0.0, 0.0 };
    double t = 0.0;
    double t_end = 10000.0;
    double h = 1.0e-5;

    ulong hash = math_util::fnv1a_init();
    int accepted_steps = 0;

    // Sample checkpoints across 9 orders of magnitude of time
    double[7] checkpoints = { 0.01, 0.4, 4.0, 40.0, 400.0, 4000.0, 10000.0 };
    int next_cp = 0;

    while (t < t_end && accepted_steps < 2500) {
        if (next_cp < 7 && t + h > checkpoints[next_cp]) {
            h = checkpoints[next_cp] - t;
        }
        if (t + h > t_end) h = t_end - t;

        // Initial guess for stages Y1, Y2
        double[3] y1 = { y[0], y[1], y[2] };
        double[3] y2 = { y[0], y[1], y[2] };

        bool converged = false;
        int newton_iters = 0;
        for (int it = 0; it < 12; it++) {
            newton_iters = it + 1;
            double[3] f1, f2;
            robertson_rhs(&y1, &f1);
            robertson_rhs(&y2, &f2);

            double[6] res;
            for (int i = 0; i < 3; i++) {
                res[i]     = -(y1[i] - y[i] - h * (A11 * f1[i] + A12 * f2[i]));
                res[i + 3] = -(y2[i] - y[i] - h * (A21 * f1[i] + A22 * f2[i]));
            }

            double[9] j1, j2;
            robertson_jac(&y1, &j1);
            robertson_jac(&y2, &j2);

            double[36] mat;
            for (int r = 0; r < 3; r++) {
                for (int c = 0; c < 3; c++) {
                    double eye = (r == c) ? 1.0 : 0.0;
                    mat[r * 6 + c]             = eye - h * A11 * j1[r * 3 + c];
                    mat[r * 6 + (c + 3)]       =     - h * A12 * j2[r * 3 + c];
                    mat[(r + 3) * 6 + c]       =     - h * A21 * j1[r * 3 + c];
                    mat[(r + 3) * 6 + (c + 3)] = eye - h * A22 * j2[r * 3 + c];
                }
            }

            if (!solve_linear_nxn(&mat[0], &res[0], 6)) break;

            double step_norm = 0.0;
            for (int i = 0; i < 3; i++) {
                y1[i] += res[i];
                y2[i] += res[i + 3];
                double s1 = math_util::fabs(res[i]) / (1.0e-10 + math_util::fabs(y1[i]));
                double s2 = math_util::fabs(res[i + 3]) / (1.0e-10 + math_util::fabs(y2[i]));
                if (s1 > step_norm) step_norm = s1;
                if (s2 > step_norm) step_norm = s2;
            }
            if (step_norm < 1.0e-11) {
                converged = true;
                break;
            }
        }

        if (!converged) {
            h *= 0.25;
            if (h < 1.0e-12) return 0xDEAD000200000001UL;
            continue;
        }

        // Embedded error indicator from stage difference scaled by step order
        double[3] f1_e, f2_e;
        robertson_rhs(&y1, &f1_e);
        robertson_rhs(&y2, &f2_e);
        double err = 0.0;
        for (int i = 0; i < 3; i++) {
            double y_be = y[i] + h * f2_e[i]; // 1st-order implicit Euler estimate
            double tol = 1.0e-7 + 1.0e-5 * math_util::fabs(y2[i]);
            double e = math_util::fabs(y2[i] - y_be) / tol;
            if (e > err) err = e;
        }

        if (err > 8.0 && h > 1.0e-9) {
            h *= 0.4;
            continue;
        }

        // Accept step
        y[0] = y2[0];
        y[1] = y2[1];
        y[2] = y2[2];
        t += h;
        accepted_steps++;

        if (next_cp < 7 && math_util::fabs(t - checkpoints[next_cp]) <= 1.0e-9 * (1.0 + checkpoints[next_cp])) {
            // Mass conservation invariant: y0 + y1 + y2 == 1.0
            double mass_err = math_util::fabs((y[0] + y[1] + y[2]) - 1.0);
            if (mass_err > 1.0e-10) return 0xDEAD000200000002UL;
            hash = math_util::fnv1a_quant(hash, y[0], 1.0e8);
            hash = math_util::fnv1a_quant(hash, y[1], 1.0e11);
            hash = math_util::fnv1a_quant(hash, y[2], 1.0e8);
            next_cp++;
        }

        // Step-size adaptation
        double fac = (newton_iters <= 4 && err < 0.8) ? 1.55 : ((newton_iters <= 6 && err < 2.0) ? 1.15 : 0.8);
        h *= fac;
        if (h > 250.0) h = 250.0;
    }

    hash = math_util::fnv1a_u64(hash, (ulong)accepted_steps);
    return hash;
}

// Oregonator (Belousov-Zhabotinsky) stiff chemical oscillator via BDF-2:
//   x' = 77.27 * (y + x * (1 - 8.375e-6 * x - y))
//   y' = (1 / 77.27) * (z - (1 + x) * y)
//   z' = 0.161 * (x - z)
fn void oregonator_rhs(double[3]* u, double[3]* f) {
    const double S = 77.27;
    const double Q = 8.375e-6;
    const double W = 0.161;
    double x = (*u)[0];
    double y = (*u)[1];
    double z = (*u)[2];
    (*f)[0] = S * (y + x * (1.0 - Q * x - y));
    (*f)[1] = (1.0 / S) * (z - (1.0 + x) * y);
    (*f)[2] = W * (x - z);
}

fn void oregonator_jac(double[3]* u, double[9]* j) {
    const double S = 77.27;
    const double Q = 8.375e-6;
    const double W = 0.161;
    double x = (*u)[0];
    double y = (*u)[1];
    (*j)[0] = S * (1.0 - 2.0 * Q * x - y);  (*j)[1] = S * (1.0 - x);        (*j)[2] = 0.0;
    (*j)[3] = -y / S;                        (*j)[4] = -(1.0 + x) / S;       (*j)[5] = 1.0 / S;
    (*j)[6] = W;                             (*j)[7] = 0.0;                  (*j)[8] = -W;
}

fn ulong run_oregonator_bdf2() {
    double[3] u_prev = { 1.0, 2.0, 3.0 };
    double[3] u_curr = { 1.0, 2.0, 3.0 };
    double dt = 0.005;
    int total_steps = 1200; // t = 0 to t = 6.0

    ulong h = math_util::fnv1a_init();

    for (int step = 0; step < total_steps; step++) {
        // Step 0 uses BDF-1 (Backward Euler), subsequent steps use BDF-2:
        //   u_{n+1} - (4/3)*u_n + (1/3)*u_{n-1} = (2/3)*dt*f(u_{n+1})
        double[3] rhs_const;
        double gamma;
        if (step == 0) {
            gamma = dt;
            for (int i = 0; i < 3; i++) rhs_const[i] = u_curr[i];
        } else {
            gamma = (2.0 / 3.0) * dt;
            for (int i = 0; i < 3; i++) {
                rhs_const[i] = (4.0 / 3.0) * u_curr[i] - (1.0 / 3.0) * u_prev[i];
            }
        }

        double[3] u_next = { u_curr[0], u_curr[1], u_curr[2] };
        for (int it = 0; it < 10; it++) {
            double[3] f;
            double[9] j;
            oregonator_rhs(&u_next, &f);
            oregonator_jac(&u_next, &j);

            double[3] res;
            double[9] mat;
            for (int r = 0; r < 3; r++) {
                res[r] = -(u_next[r] - rhs_const[r] - gamma * f[r]);
                for (int c = 0; c < 3; c++) {
                    mat[r * 3 + c] = (r == c ? 1.0 : 0.0) - gamma * j[r * 3 + c];
                }
            }
            if (!solve_linear_nxn(&mat[0], &res[0], 3)) return 0xDEAD000200000003UL;
            double norm = 0.0;
            for (int i = 0; i < 3; i++) {
                u_next[i] += res[i];
                double d = math_util::fabs(res[i]) / (1.0e-9 + math_util::fabs(u_next[i]));
                if (d > norm) norm = d;
            }
            if (norm < 1.0e-11) break;
        }

        u_prev = u_curr;
        u_curr = u_next;

        if ((step + 1) % 150 == 0) {
            h = math_util::fnv1a_quant(h, u_curr[0], 1.0e6);
            h = math_util::fnv1a_quant(h, u_curr[1], 1.0e6);
            h = math_util::fnv1a_quant(h, u_curr[2], 1.0e6);
        }
    }
    return h;
}

fn ulong run_stiff_kinetics() {
    ulong h1 = run_robertson_radau();
    if ((h1 >> 48) == 0xDEADUL) return h1;
    ulong h2 = run_oregonator_bdf2();
    if ((h2 >> 48) == 0xDEADUL) return h2;
    return math_util::fnv1a_u64(h1, h2);
}
