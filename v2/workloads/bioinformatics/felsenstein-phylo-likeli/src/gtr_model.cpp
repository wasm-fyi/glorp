#include "gtr_model.hpp"
#include <math.h>

static double lgamma_lanczos(double z) {
    static const double c[7] = {
        1.000000000190015,
        76.18009172947146,
        -86.50532032941677,
        24.01409824083091,
        -1.231739572450155,
        0.1208650973866179e-2,
        -0.5395239384953e-5
    };
    double x = z;
    double y = z;
    double tmp = x + 5.5;
    tmp -= (x + 0.5) * log(tmp);
    double ser = c[0];
    for (int j = 1; j <= 6; ++j) {
        y += 1.0;
        ser += c[j] / y;
    }
    return -tmp + log(2.5066282746310005 * ser / x);
}

// Regularized lower incomplete gamma P(a, x)
static double reg_gamma_p(double a, double x) {
    if (x <= 0.0) return 0.0;
    double gln = lgamma_lanczos(a);
    if (x < a + 1.0) {
        double ap = a;
        double sum = 1.0 / a;
        double del = sum;
        for (int n = 1; n <= 120; ++n) {
            ap += 1.0;
            del *= x / ap;
            sum += del;
            if (fabs(del) < fabs(sum) * 1e-14) break;
        }
        return sum * exp(-x + a * log(x) - gln);
    } else {
        // Continued fraction for Q(a, x) = 1 - P(a, x)
        double b = x + 1.0 - a;
        double c = 1.0 / 1e-30;
        double d = 1.0 / b;
        double h = d;
        for (int i = 1; i <= 120; ++i) {
            double an = -((double)i) * ((double)i - a);
            b += 2.0;
            d = an * d + b;
            if (fabs(d) < 1e-30) d = 1e-30;
            c = b + an / c;
            if (fabs(c) < 1e-30) c = 1e-30;
            d = 1.0 / d;
            double del = d * c;
            h *= del;
            if (fabs(del - 1.0) < 1e-14) break;
        }
        double q = exp(-x + a * log(x) - gln) * h;
        double p = 1.0 - q;
        return p < 0.0 ? 0.0 : (p > 1.0 ? 1.0 : p);
    }
}

static double gamma_quantile(double p, double alpha) {
    if (p <= 0.0) return 0.0;
    if (p >= 1.0) return 1e6;
    double lo = 0.0;
    double hi = alpha * 4.0 + 16.0;
    while (reg_gamma_p(alpha, hi) < p) {
        hi *= 2.0;
    }
    for (int it = 0; it < 64; ++it) {
        double mid = 0.5 * (lo + hi);
        if (reg_gamma_p(alpha, mid) < p) {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    return 0.5 * (lo + hi) / alpha; // Scaled for Gamma(alpha, alpha) with mean 1
}

static void compute_discrete_gamma_4(double alpha, double rates_out[4]) {
    // Yang (1994) discrete Gamma category means:
    // r_k = K * (P(alpha+1, alpha*q_{k+1}) - P(alpha+1, alpha*q_k))
    double q[5];
    q[0] = 0.0;
    q[1] = gamma_quantile(0.25, alpha);
    q[2] = gamma_quantile(0.50, alpha);
    q[3] = gamma_quantile(0.75, alpha);

    double prev_inc = 0.0;
    double sum = 0.0;
    for (int k = 0; k < 3; ++k) {
        double inc = reg_gamma_p(alpha + 1.0, alpha * q[k + 1]);
        rates_out[k] = 4.0 * (inc - prev_inc);
        prev_inc = inc;
        sum += rates_out[k];
    }
    rates_out[3] = 4.0 * (1.0 - prev_inc);
    sum += rates_out[3];

    double inv_mean = 4.0 / sum;
    for (int k = 0; k < 4; ++k) {
        rates_out[k] *= inv_mean;
    }
}

static void jacobi_4x4(double A[4][4], double evals[4], double V[4][4]) {
    for (int i = 0; i < 4; ++i) {
        for (int j = 0; j < 4; ++j) {
            V[i][j] = (i == j) ? 1.0 : 0.0;
        }
    }
    for (int sweep = 0; sweep < 32; ++sweep) {
        double off = 0.0;
        for (int p = 0; p < 4; ++p) {
            for (int q = p + 1; q < 4; ++q) {
                off += fabs(A[p][q]);
            }
        }
        if (off < 1e-15) break;

        for (int p = 0; p < 4; ++p) {
            for (int q = p + 1; q < 4; ++q) {
                double g = A[p][q];
                if (fabs(g) < 1e-16) continue;
                double tau = (A[q][q] - A[p][p]) / (2.0 * g);
                double t = (tau >= 0.0)
                    ? 1.0 / (tau + sqrt(1.0 + tau * tau))
                    : -1.0 / (-tau + sqrt(1.0 + tau * tau));
                double c = 1.0 / sqrt(1.0 + t * t);
                double s = t * c;

                double app = A[p][p];
                double aqq = A[q][q];
                A[p][p] = app - t * g;
                A[q][q] = aqq + t * g;
                A[p][q] = 0.0;
                A[q][p] = 0.0;

                for (int r = 0; r < 4; ++r) {
                    if (r == p || r == q) continue;
                    double arp = A[r][p];
                    double arq = A[r][q];
                    A[r][p] = A[p][r] = c * arp - s * arq;
                    A[r][q] = A[q][r] = s * arp + c * arq;
                }
                for (int r = 0; r < 4; ++r) {
                    double vrp = V[r][p];
                    double vrq = V[r][q];
                    V[r][p] = c * vrp - s * vrq;
                    V[r][q] = s * vrp + c * vrq;
                }
            }
        }
    }
    for (int i = 0; i < 4; ++i) {
        evals[i] = A[i][i];
    }
}

bool build_gtr_gamma_model(const GtrParams& params, GtrGammaModel& out) {
    double pi_sum = 0.0;
    for (int i = 0; i < 4; ++i) {
        out.pi[i] = params.pi[i];
        pi_sum += params.pi[i];
    }
    if (pi_sum <= 0.0) return false;
    for (int i = 0; i < 4; ++i) {
        out.pi[i] /= pi_sum;
    }

    // Build unnormalized Q matrix:
    // rates: 0:AC, 1:AG, 2:AT, 3:CG, 4:CT, 5:GT
    double Q[4][4] = {};
    const int idx[4][4] = {
        {-1, 0, 1, 2},
        { 0,-1, 3, 4},
        { 1, 3,-1, 5},
        { 2, 4, 5,-1}
    };
    double mean_rate = 0.0;
    for (int i = 0; i < 4; ++i) {
        double row_sum = 0.0;
        for (int j = 0; j < 4; ++j) {
            if (i != j) {
                Q[i][j] = params.rates[idx[i][j]] * out.pi[j];
                row_sum += Q[i][j];
            }
        }
        Q[i][i] = -row_sum;
        mean_rate += out.pi[i] * row_sum;
    }
    if (mean_rate <= 0.0) return false;

    double inv_mu = 1.0 / mean_rate;
    for (int i = 0; i < 4; ++i) {
        for (int j = 0; j < 4; ++j) {
            Q[i][j] *= inv_mu;
        }
    }

    // Symmetrize: S = Pi^{1/2} * Q * Pi^{-1/2}
    double sq_pi[4], inv_sq_pi[4];
    double S[4][4];
    for (int i = 0; i < 4; ++i) {
        sq_pi[i] = sqrt(out.pi[i]);
        inv_sq_pi[i] = 1.0 / sq_pi[i];
    }
    for (int i = 0; i < 4; ++i) {
        for (int j = 0; j < 4; ++j) {
            S[i][j] = sq_pi[i] * Q[i][j] * inv_sq_pi[j];
        }
    }

    double U[4][4];
    jacobi_4x4(S, out.evals, U);
    for (int k = 0; k < 4; ++k) {
        if (out.evals[k] > -1e-12) out.evals[k] = 0.0;
    }

    // p_left[i][k] = Pi^{-1/2}[i] * U[i][k]
    // p_right[k][j] = U[j][k] * Pi^{1/2}[j]
    for (int i = 0; i < 4; ++i) {
        for (int k = 0; k < 4; ++k) {
            out.p_left[i][k] = inv_sq_pi[i] * U[i][k];
            out.p_right[k][i] = U[i][k] * sq_pi[i];
        }
    }

    compute_discrete_gamma_4(params.alpha, out.gamma_rates);
    return true;
}

void compute_transition_4cat(double branch_len, const GtrGammaModel& model, TransMatrices4Cat& out) {
    for (int c = 0; c < 4; ++c) {
        double rt = branch_len * model.gamma_rates[c];
        double e_lam[4];
        for (int k = 0; k < 4; ++k) {
            e_lam[k] = exp(model.evals[k] * rt);
        }
        // P[a][b] = sum_k p_left[a][k] * e_lam[k] * p_right[k][b]
        for (int b = 0; b < 4; ++b) {
            float pcol[4];
            for (int a = 0; a < 4; ++a) {
                double s = 0.0;
                for (int k = 0; k < 4; ++k) {
                    s += model.p_left[a][k] * e_lam[k] * model.p_right[k][b];
                }
                if (s < 0.0) s = 0.0;
                pcol[a] = (float)s;
            }
            out.col[c][b] = wasm_f32x4_make(pcol[0], pcol[1], pcol[2], pcol[3]);
        }
    }
}
