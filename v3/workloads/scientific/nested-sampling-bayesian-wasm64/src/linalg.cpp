#include "linalg.hpp"
#include <math.h>

namespace ns {

void compute_mean_cov(int n, int d, const double* pts, double* mean, double* cov) {
    for (int j = 0; j < d; j++) mean[j] = 0.0;
    for (int i = 0; i < n; i++) {
        const double* p = pts + i * d;
        for (int j = 0; j < d; j++) mean[j] += p[j];
    }
    double inv_n = (n > 0) ? (1.0 / static_cast<double>(n)) : 0.0;
    for (int j = 0; j < d; j++) mean[j] *= inv_n;

    for (int j = 0; j < d * d; j++) cov[j] = 0.0;
    double inv_dof = (n > 1) ? (1.0 / static_cast<double>(n - 1)) : 1.0;
    for (int i = 0; i < n; i++) {
        const double* p = pts + i * d;
        for (int j = 0; j < d; j++) {
            double dj = p[j] - mean[j];
            for (int k = 0; k <= j; k++) {
                cov[j * d + k] += dj * (p[k] - mean[k]);
            }
        }
    }
    for (int j = 0; j < d; j++) {
        for (int k = 0; k <= j; k++) {
            double v = cov[j * d + k] * inv_dof;
            cov[j * d + k] = v;
            cov[k * d + j] = v;
        }
    }
}

static bool try_cholesky(int d, const double* cov, double jitter, double* L) {
    for (int i = 0; i < d * d; i++) L[i] = 0.0;
    for (int i = 0; i < d; i++) {
        for (int j = 0; j <= i; j++) {
            double sum = cov[i * d + j];
            if (i == j) sum += jitter;
            for (int k = 0; k < j; k++) {
                sum -= L[i * d + k] * L[j * d + k];
            }
            if (i == j) {
                if (sum <= 1e-18 || isnan(sum)) return false;
                L[i * d + j] = sqrt(sum);
            } else {
                L[i * d + j] = sum / L[j * d + j];
            }
        }
    }
    return true;
}

bool cholesky_decomp(int d, const double* cov, double* L) {
    double jitter = 1e-12;
    for (int attempt = 0; attempt < 10; attempt++) {
        if (try_cholesky(d, cov, jitter, L)) return true;
        jitter *= 10.0;
    }
    // Diagonal fallback
    for (int i = 0; i < d * d; i++) L[i] = 0.0;
    for (int i = 0; i < d; i++) {
        double v = cov[i * d + i];
        L[i * d + i] = sqrt(v > 1e-6 ? v : 1e-6);
    }
    return false;
}

double cholesky_log_det(int d, const double* L) {
    double ld = 0.0;
    for (int i = 0; i < d; i++) {
        double v = L[i * d + i];
        ld += 2.0 * log(v > 1e-30 ? v : 1e-30);
    }
    return ld;
}

double mahalanobis_sq_from_cholesky(int d, const double* L, const double* diff) {
    double y[MAX_DIM];
    double sq = 0.0;
    for (int i = 0; i < d; i++) {
        double sum = diff[i];
        for (int k = 0; k < i; k++) {
            sum -= L[i * d + k] * y[k];
        }
        double yi = sum / L[i * d + i];
        y[i] = yi;
        sq += yi * yi;
    }
    return sq;
}

void cholesky_mul_vec(int d, const double* L, const double* x, double* y) {
    for (int i = 0; i < d; i++) {
        double s = 0.0;
        for (int k = 0; k <= i; k++) {
            s += L[i * d + k] * x[k];
        }
        y[i] = s;
    }
}

void symmetric_dominant_eigenvector(int d, const double* A, double* v_max, double* eigvals) {
    double M[MAX_DIM * MAX_DIM];
    double V[MAX_DIM * MAX_DIM];
    for (int i = 0; i < d; i++) {
        for (int j = 0; j < d; j++) {
            M[i * d + j] = A[i * d + j];
            V[i * d + j] = (i == j) ? 1.0 : 0.0;
        }
    }

    for (int sweep = 0; sweep < 25; sweep++) {
        int p = 0, q = 1;
        double max_off = 0.0;
        for (int i = 0; i < d; i++) {
            for (int j = i + 1; j < d; j++) {
                double av = fabs(M[i * d + j]);
                if (av > max_off) {
                    max_off = av;
                    p = i;
                    q = j;
                }
            }
        }
        if (max_off < 1e-12) break;

        double app = M[p * d + p];
        double aqq = M[q * d + q];
        double apq = M[p * d + q];
        double tau = (aqq - app) / (2.0 * apq);
        double t = (tau >= 0.0)
            ? (1.0 / (tau + sqrt(1.0 + tau * tau)))
            : (-1.0 / (-tau + sqrt(1.0 + tau * tau)));
        double c = 1.0 / sqrt(1.0 + t * t);
        double s = t * c;

        M[p * d + p] = app - t * apq;
        M[q * d + q] = aqq + t * apq;
        M[p * d + q] = 0.0;
        M[q * d + p] = 0.0;

        for (int r = 0; r < d; r++) {
            if (r == p || r == q) continue;
            double mrp = M[r * d + p];
            double mrq = M[r * d + q];
            M[r * d + p] = c * mrp - s * mrq;
            M[p * d + r] = M[r * d + p];
            M[r * d + q] = s * mrp + c * mrq;
            M[q * d + r] = M[r * d + q];
        }
        for (int r = 0; r < d; r++) {
            double vrp = V[r * d + p];
            double vrq = V[r * d + q];
            V[r * d + p] = c * vrp - s * vrq;
            V[r * d + q] = s * vrp + c * vrq;
        }
    }

    int best = 0;
    for (int i = 0; i < d; i++) {
        eigvals[i] = M[i * d + i];
        if (eigvals[i] > eigvals[best]) best = i;
    }
    for (int i = 0; i < d; i++) {
        v_max[i] = V[i * d + best];
    }
}

double logsumexp2(double a, double b) {
    if (a < -1e290) return b;
    if (b < -1e290) return a;
    if (a > b) {
        return a + log(1.0 + exp(b - a));
    }
    return b + log(1.0 + exp(a - b));
}

double log_unit_ball_volume(int d) {
    // ln(pi^(d/2) / Gamma(d/2 + 1))
    static const double lgamma_half[13] = {
        0.0,               // Gamma(1) = 1
        -0.120782237635245, // ln(Gamma(1.5)) = ln(sqrt(pi)/2)
        0.0,               // Gamma(2) = 1
        0.284682870472919, // ln(Gamma(2.5))
        0.693147180559945, // ln(Gamma(3)) = ln(2)
        1.200973602347074, // ln(Gamma(3.5))
        1.791759469228055, // ln(Gamma(4)) = ln(6)
        2.453736570842442, // ln(Gamma(4.5))
        3.178053830347946, // ln(Gamma(5)) = ln(24)
        3.957813967618716, // ln(Gamma(5.5))
        4.787491742782046, // ln(Gamma(6)) = ln(120)
        5.662562059857141, // ln(Gamma(6.5))
        6.579251212010101  // ln(Gamma(7)) = ln(720)
    };
    double half_d = 0.5 * static_cast<double>(d);
    double lg = (d >= 0 && d <= 12) ? lgamma_half[d] : (half_d * log(half_d) - half_d);
    return half_d * log(M_PI) - lg;
}

} // namespace ns
