module quadrature;

import math_simd;

@nogc nothrow:

enum int NV = 28; // 28-point Gauss-Hermite discrete velocity quadrature

struct VelocityGrid {
    double[NV] v;      // Discrete velocities
    double[NV] v2;     // v^2 precomputed
    double[NV] w;      // Quadrature weights including exp(+x^2) factor
    double[NV] w_gh;   // Standard Gauss-Hermite weights (integrating exp(-x^2))
}

/**
 * Generates exact 28-point Gauss-Hermite quadrature nodes and weights via the
 * Golub-Welsch tridiagonal Jacobi matrix eigensolver:
 *   J[k, k+1] = sqrt((k + 1) / 2), eigenvalues = nodes z_k, weights = sqrt(pi) * V[0, k]^2.
 * Scales velocity nodes by v_scale so the discrete velocity space spans [-7.0, +7.0].
 */
bool initGaussHermiteGrid(VelocityGrid* vg, double v_scale) {
    double[NV * NV] J;
    double[NV * NV] V;

    for (int i = 0; i < NV * NV; i++) {
        J[i] = 0.0;
        V[i] = 0.0;
    }
    for (int i = 0; i < NV; i++) {
        V[i * NV + i] = 1.0;
        if (i + 1 < NV) {
            double off = sqrt_hw(0.5 * cast(double)(i + 1));
            J[i * NV + (i + 1)] = off;
            J[(i + 1) * NV + i] = off;
        }
    }

    // Cyclic Jacobi eigensolver on symmetric 28x28 Jacobi matrix
    for (int sweep = 0; sweep < 18; sweep++) {
        double off_norm = 0.0;
        for (int p = 0; p < NV - 1; p++) {
            for (int q = p + 1; q < NV; q++) {
                double jpq = J[p * NV + q];
                off_norm += fabs_hw(jpq);
                if (fabs_hw(jpq) < 1e-14) continue;

                double tau = (J[q * NV + q] - J[p * NV + p]) / (2.0 * jpq);
                double t = (tau >= 0.0)
                    ? (1.0 / (tau + sqrt_hw(1.0 + tau * tau)))
                    : (-1.0 / (-tau + sqrt_hw(1.0 + tau * tau)));
                double c = 1.0 / sqrt_hw(1.0 + t * t);
                double s = t * c;

                J[p * NV + p] -= t * jpq;
                J[q * NV + q] += t * jpq;
                J[p * NV + q] = 0.0;
                J[q * NV + p] = 0.0;

                for (int r = 0; r < NV; r++) {
                    if (r != p && r != q) {
                        double jrp = J[r * NV + p];
                        double jrq = J[r * NV + q];
                        J[r * NV + p] = c * jrp - s * jrq;
                        J[p * NV + r] = J[r * NV + p];
                        J[r * NV + q] = s * jrp + c * jrq;
                        J[q * NV + r] = J[r * NV + q];
                    }
                    double vrp = V[r * NV + p];
                    double vrq = V[r * NV + q];
                    V[r * NV + p] = c * vrp - s * vrq;
                    V[r * NV + q] = s * vrp + c * vrq;
                }
            }
        }
        if (off_norm < 1e-13) break;
    }

    double[NV] z_nodes;
    double[NV] w_nodes;
    for (int k = 0; k < NV; k++) {
        z_nodes[k] = J[k * NV + k];
        double v0k = V[0 * NV + k];
        w_nodes[k] = SQRT_PI * v0k * v0k;
    }

    // Sort ascending by velocity node
    for (int i = 1; i < NV; i++) {
        double zk = z_nodes[i];
        double wk = w_nodes[i];
        int j = i - 1;
        while (j >= 0 && z_nodes[j] > zk) {
            z_nodes[j + 1] = z_nodes[j];
            w_nodes[j + 1] = w_nodes[j];
            j--;
        }
        z_nodes[j + 1] = zk;
        w_nodes[j + 1] = wk;
    }

    double sum_w = 0.0;
    double sum_v2w = 0.0;
    for (int k = 0; k < NV; k++) {
        double z = z_nodes[k];
        double w_gh = w_nodes[k];
        double vx = z * v_scale;
        vg.v[k] = vx;
        vg.v2[k] = vx * vx;
        vg.w_gh[k] = w_gh;
        vg.w[k] = w_gh * exp_f64(z * z) * v_scale;
        sum_w += w_gh;
        sum_v2w += z * z * w_gh;
    }

    if (fabs_hw(sum_w - SQRT_PI) > 1e-8) return false;
    if (fabs_hw(sum_v2w - 0.5 * SQRT_PI) > 1e-8) return false;
    return true;
}

/**
 * Evaluates Chu-reduced 1D Maxwellian equilibrium distributions (g_eq, h_eq)
 * for monatomic gas (gamma = 5/3, internal degrees K = 2 in y-z directions).
 */
pragma(inline, true)
void maxwellianChu(
    const VelocityGrid* vg,
    double rho, double u, double T,
    double* g_eq, double* h_eq
) {
    double inv_2T = 1.0 / (2.0 * T);
    double coef = rho * INV_SQRT_2PI / sqrt_hw(T);
    double twoT = 2.0 * T;

    for (int k = 0; k < NV; k++) {
        double dv = vg.v[k] - u;
        double ge = coef * exp_f64(-dv * dv * inv_2T);
        g_eq[k] = ge;
        h_eq[k] = twoT * ge;
    }
}
