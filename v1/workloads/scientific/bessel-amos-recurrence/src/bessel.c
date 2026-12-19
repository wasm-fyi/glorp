#include "bessel.h"
#include "glorp_shim.h"
#include <math.h>

#define EULER_GAMMA 0.57721566490153286060651209008240243

void bessel_jy_hankel(int n, double x, double *j_val, double *y_val) {
    double mu = 4.0 * (double)n * (double)n;
    double eight_x = 8.0 * x;
    double p_sum = 1.0;
    double q_sum = 0.0;
    double term = 1.0;
    double prev_abs = 1e300;

    for (int k = 1; k <= 28; k++) {
        double odd = (double)(2 * k - 1);
        term *= (mu - odd * odd) / ((double)k * eight_x);
        double cur_abs = fabs(term);
        if (cur_abs > prev_abs && k > 2) {
            break;
        }
        prev_abs = cur_abs;

        int mod4 = k & 3;
        if (mod4 == 1) {
            q_sum += term;
        } else if (mod4 == 2) {
            p_sum -= term;
        } else if (mod4 == 3) {
            q_sum -= term;
        } else {
            p_sum += term;
        }
        if (cur_abs < 1e-17 * (fabs(p_sum) + fabs(q_sum))) {
            break;
        }
    }

    double chi = x - (0.5 * (double)n + 0.25) * M_PI;
    double amp = sqrt(2.0 / (M_PI * x));
    double sc = cos(chi);
    double ss = sin(chi);
    *j_val = amp * (p_sum * sc - q_sum * ss);
    *y_val = amp * (p_sum * ss + q_sum * sc);
}

/* Miller backward recurrence for J_0..J_m_out (m_out >= nmax) normalized by Neumann sum */
static void miller_j_array(int m_out, double x, double *j_buf) {
    int m_start = m_out;
    int xi = (int)ceil(x);
    if (xi > m_start) m_start = xi;
    m_start += 56;
    if (m_start & 1) m_start += 1;

    double *work = (double *)glorp_calloc((size_t)(m_start + 2), sizeof(double));
    double f_next = 0.0;
    double f_cur = 1.0e-150;
    double sum_even = 0.0;
    double two_over_x = 2.0 / x;

    for (int k = m_start; k >= 1; k--) {
        if (k <= m_start) {
            work[k] = f_cur;
        }
        if ((k & 1) == 0 && k > 0) {
            sum_even += f_cur;
        }
        double f_prev = (double)k * two_over_x * f_cur - f_next;
        f_next = f_cur;
        f_cur = f_prev;

        if (fabs(f_cur) > 1.0e100) {
            double inv = 1.0e-100;
            f_cur *= inv;
            f_next *= inv;
            sum_even *= inv;
            for (int r = k; r <= m_start; r++) {
                work[r] *= inv;
            }
        }
    }
    work[0] = f_cur;
    double norm = work[0] + 2.0 * sum_even;
    double inv_norm = 1.0 / norm;

    for (int k = 0; k <= m_out; k++) {
        j_buf[k] = work[k] * inv_norm;
    }
}

void bessel_jy_seq(int nmax, double x, double *J_out, double *Y_out) {
    if (x >= 28.0 && nmax < (int)x) {
        double j0, y0, j1, y1;
        bessel_jy_hankel(0, x, &j0, &y0);
        bessel_jy_hankel(1, x, &j1, &y1);
        J_out[0] = j0;
        Y_out[0] = y0;
        if (nmax >= 1) {
            J_out[1] = j1;
            Y_out[1] = y1;
        }
        double two_over_x = 2.0 / x;
        for (int n = 1; n < nmax; n++) {
            J_out[n + 1] = (double)n * two_over_x * J_out[n] - J_out[n - 1];
            Y_out[n + 1] = (double)n * two_over_x * Y_out[n] - Y_out[n - 1];
        }
        return;
    }

    int m_neumann = nmax + 48;
    int xi = (int)ceil(x) + 40;
    if (xi > m_neumann) m_neumann = xi;
    if (m_neumann & 1) m_neumann += 1;

    double *j_all = (double *)glorp_calloc((size_t)(m_neumann + 2), sizeof(double));
    miller_j_array(m_neumann, x, j_all);

    for (int n = 0; n <= nmax; n++) {
        J_out[n] = j_all[n];
    }

    /* Neumann series for Y_0(x) and Y_1(x) using J_k(x) with zero cancellation */
    double log_term = log(0.5 * x) + EULER_GAMMA;
    double sum_y0 = 0.0;
    double sum_y1 = 0.0;
    double sign = 1.0;
    for (int m = 1; 2 * m + 1 <= m_neumann; m++) {
        double coeff = sign / (double)m;
        sum_y0 += coeff * j_all[2 * m];
        sum_y1 += coeff * (j_all[2 * m - 1] - j_all[2 * m + 1]);
        sign = -sign;
    }

    double two_over_pi = 2.0 / M_PI;
    Y_out[0] = two_over_pi * (log_term * j_all[0] + 2.0 * sum_y0);
    if (nmax >= 1) {
        double y1_series = two_over_pi * (log_term * j_all[1] - j_all[0] / x - sum_y1);
        /* Refine via Wronskian when |J_0| is well-conditioned */
        if (fabs(j_all[0]) > 0.35) {
            Y_out[1] = (j_all[1] * Y_out[0] - two_over_pi / x) / j_all[0];
        } else {
            Y_out[1] = y1_series;
        }
    }

    /* Upward recurrence for Y_n is unconditionally stable */
    double two_over_x = 2.0 / x;
    for (int n = 1; n < nmax; n++) {
        Y_out[n + 1] = (double)n * two_over_x * Y_out[n] - Y_out[n - 1];
    }
}

/* Miller backward recurrence for I_0..I_nmax normalized by I_0 + 2*sum I_{2m} = exp(x) */
static void miller_i_array(int nmax, double x, double *I_out) {
    int m_start = nmax + (int)ceil(x) + 56;
    if (m_start & 1) m_start += 1;

    double *work = (double *)glorp_calloc((size_t)(m_start + 2), sizeof(double));
    double f_next = 0.0;
    double f_cur = 1.0e-150;
    double sum_even = 0.0;
    double two_over_x = 2.0 / x;

    for (int k = m_start; k >= 1; k--) {
        if (k <= nmax) {
            work[k] = f_cur;
        }
        if ((k & 1) == 0) {
            sum_even += f_cur;
        }
        double f_prev = (double)k * two_over_x * f_cur + f_next;
        f_next = f_cur;
        f_cur = f_prev;

        if (fabs(f_cur) > 1.0e100) {
            double inv = 1.0e-100;
            f_cur *= inv;
            f_next *= inv;
            sum_even *= inv;
            for (int r = k; r <= nmax; r++) {
                work[r] *= inv;
            }
        }
    }
    work[0] = f_cur;
    double norm = work[0] + 2.0 * sum_even;
    double scale = exp(x) / norm;

    for (int k = 0; k <= nmax; k++) {
        I_out[k] = work[k] * scale;
    }
}

/* Lentz-Steed continued fraction for K_1(x)/K_0(x), valid for x >= 2.0 */
static double steed_k_ratio(double x) {
    double f = x + 0.5;
    double C = f;
    double D = 0.0;
    for (int k = 1; k <= 200; k++) {
        double ak = -((double)k - 0.5) * ((double)k - 0.5);
        double bk = 2.0 * (x + (double)k);
        D = bk + ak * D;
        if (fabs(D) < 1e-30) D = 1e-30;
        C = bk + ak / C;
        if (fabs(C) < 1e-30) C = 1e-30;
        D = 1.0 / D;
        double delta = C * D;
        f *= delta;
        if (fabs(delta - 1.0) < 1.0e-15) {
            break;
        }
    }
    return f / x;
}

void bessel_ik_seq(int nmax, double x, double *I_out, double *K_out) {
    miller_i_array(nmax, x, I_out);

    if (x < 2.0) {
        /* Small-x power series for K_0(x), then Wronskian for K_1(x) */
        double x2_4 = 0.25 * x * x;
        double log_term = -(log(0.5 * x) + EULER_GAMMA);
        double k0 = log_term * I_out[0];
        double term = 1.0;
        double h_k = 0.0;
        for (int k = 1; k <= 24; k++) {
            term *= x2_4 / ((double)k * (double)k);
            h_k += 1.0 / (double)k;
            k0 += term * h_k;
            if (term * h_k < 1.0e-17 * fabs(k0)) {
                break;
            }
        }
        K_out[0] = k0;
        if (nmax >= 1) {
            K_out[1] = (1.0 / x - I_out[1] * k0) / I_out[0];
        }
    } else {
        double ratio = steed_k_ratio(x);
        double k0 = 1.0 / (x * (I_out[0] * ratio + I_out[1]));
        K_out[0] = k0;
        if (nmax >= 1) {
            K_out[1] = ratio * k0;
        }
    }

    /* Upward recurrence for K_n is strictly positive and unconditionally stable */
    double two_over_x = 2.0 / x;
    for (int n = 1; n < nmax; n++) {
        K_out[n + 1] = (double)n * two_over_x * K_out[n] + K_out[n - 1];
    }
}
