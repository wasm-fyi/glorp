#include "mie.h"
#include <math.h>

static inline cpx_t cpx_add(cpx_t a, cpx_t b) { return (cpx_t){a.re + b.re, a.im + b.im}; }
static inline cpx_t cpx_sub(cpx_t a, cpx_t b) { return (cpx_t){a.re - b.re, a.im - b.im}; }
static inline cpx_t cpx_mul(cpx_t a, cpx_t b) {
    return (cpx_t){a.re * b.re - a.im * b.im, a.re * b.im + a.im * b.re};
}
static inline cpx_t cpx_div(cpx_t a, cpx_t b) {
    double d = b.re * b.re + b.im * b.im;
    return (cpx_t){(a.re * b.re + a.im * b.im) / d, (a.im * b.re - a.re * b.im) / d};
}
static inline double cpx_abs(cpx_t a) { return sqrt(a.re * a.re + a.im * a.im); }

void bhmie_compute(double x, double m_re, double m_im, MieResult *out) {
    const double pi = 3.14159265358979323846;
    cpx_t refrel = {m_re, m_im};
    cpx_t y = {x * m_re, x * m_im};
    double ymod = cpx_abs(y);

    /* Wiscombe truncation order */
    double xstop = x + 4.0 * pow(x, 1.0 / 3.0) + 2.0;
    int nstop = (int)ceil(xstop);
    if (nstop < 4) nstop = 4;
    int nmx = (int)ceil(xstop > ymod ? xstop : ymod) + 16;

    cpx_t *d_arr = (cpx_t *)glorp_malloc(sizeof(cpx_t) * (size_t)(nmx + 2));
    d_arr[nmx].re = 0.0;
    d_arr[nmx].im = 0.0;

    cpx_t inv_y = cpx_div((cpx_t){1.0, 0.0}, y);
    mie_downward_d_tail(d_arr, nmx, inv_y.re, inv_y.im, 0.0, 0.0);

    double *mu = (double *)glorp_malloc(sizeof(double) * MIE_NANG);
    double *sin_t = (double *)glorp_malloc(sizeof(double) * MIE_NANG);
    double *pi0 = (double *)glorp_malloc(sizeof(double) * MIE_NANG);
    double *pi1 = (double *)glorp_malloc(sizeof(double) * MIE_NANG);
    double *tau = (double *)glorp_malloc(sizeof(double) * MIE_NANG);
    double *s1_re = (double *)glorp_calloc(MIE_NANG, sizeof(double));
    double *s1_im = (double *)glorp_calloc(MIE_NANG, sizeof(double));
    double *s2_re = (double *)glorp_calloc(MIE_NANG, sizeof(double));
    double *s2_im = (double *)glorp_calloc(MIE_NANG, sizeof(double));

    double dtheta = pi / (double)(MIE_NANG - 1);
    for (int j = 0; j < MIE_NANG; ++j) {
        double theta = (double)j * dtheta;
        mu[j] = cos(theta);
        sin_t[j] = sin(theta);
        pi0[j] = 0.0;
        pi1[j] = 1.0;
    }

    /* Riccati-Bessel upward recurrence initialization */
    double psi0 = cos(x);
    double psi1 = sin(x);
    double chi0 = -sin(x);
    double chi1 = cos(x);
    cpx_t xi1 = {psi1, -chi1};

    double qsca = 0.0;
    double qext = 0.0;
    double g_numer = 0.0;
    cpx_t s_back = {0.0, 0.0};
    cpx_t an_prev = {0.0, 0.0};
    cpx_t bn_prev = {0.0, 0.0};

    double p_sign = -1.0;
    for (int n = 1; n <= nstop; ++n) {
        double en = (double)n;
        double fn = (2.0 * en + 1.0) / (en * (en + 1.0));

        double psi = (2.0 * en - 1.0) * psi1 / x - psi0;
        double chi = (2.0 * en - 1.0) * chi1 / x - chi0;
        cpx_t xi = {psi, -chi};

        /* Mie coefficients a_n and b_n */
        cpx_t dn = d_arr[n];
        cpx_t t_a = cpx_add(cpx_div(dn, refrel), (cpx_t){en / x, 0.0});
        cpx_t an = cpx_div(
            cpx_sub((cpx_t){t_a.re * psi - psi1, t_a.im * psi}, (cpx_t){0.0, 0.0}),
            cpx_sub(cpx_mul(t_a, xi), xi1)
        );

        cpx_t t_b = cpx_add(cpx_mul(refrel, dn), (cpx_t){en / x, 0.0});
        cpx_t bn = cpx_div(
            (cpx_t){t_b.re * psi - psi1, t_b.im * psi},
            cpx_sub(cpx_mul(t_b, xi), xi1)
        );

        qsca += (2.0 * en + 1.0) * (an.re * an.re + an.im * an.im + bn.re * bn.re + bn.im * bn.im);
        qext += (2.0 * en + 1.0) * (an.re + bn.re);

        if (n > 1) {
            double c_cross = ((en - 1.0) * (en + 1.0)) / en;
            double c_self = (2.0 * en - 1.0) / ((en - 1.0) * en);
            double dot_ab = (an_prev.re * an.re + an_prev.im * an.im) +
                            (bn_prev.re * bn.re + bn_prev.im * bn.im);
            double dot_cross = an_prev.re * bn_prev.re + an_prev.im * bn_prev.im;
            g_numer += c_cross * dot_ab + c_self * dot_cross;
        }

        double p_coef = (2.0 * en + 1.0) * p_sign;
        s_back.re += p_coef * (an.re - bn.re);
        s_back.im += p_coef * (an.im - bn.im);
        p_sign = -p_sign;

        for (int j = 0; j < MIE_NANG; ++j) {
            tau[j] = en * mu[j] * pi1[j] - (en + 1.0) * pi0[j];
        }

        mie_simd_accum_angles(MIE_NANG, fn, an.re, an.im, bn.re, bn.im, pi1, tau, s1_re, s1_im, s2_re, s2_im);

        /* Advance Legendre pi_n */
        for (int j = 0; j < MIE_NANG; ++j) {
            double next_pi = ((2.0 * en + 1.0) * mu[j] * pi1[j] - (en + 1.0) * pi0[j]) / en;
            pi0[j] = pi1[j];
            pi1[j] = next_pi;
        }

        psi0 = psi1;
        psi1 = psi;
        chi0 = chi1;
        chi1 = chi;
        xi1 = xi;
        an_prev = an;
        bn_prev = bn;
    }

    double inv_x2 = 2.0 / (x * x);
    out->qsca = inv_x2 * qsca;
    out->qext = inv_x2 * qext;
    out->qabs = out->qext - out->qsca;
    out->qback = (s_back.re * s_back.re + s_back.im * s_back.im) / (x * x);
    double g = qsca > 1e-18 ? (2.0 * g_numer / qsca) : 0.0;
    out->g_asym = g;
    out->qpr = out->qext - g * out->qsca;
    out->nstop = nstop;
    out->recovered_from_exn = 0;

    for (int j = 0; j < MIE_NANG; ++j) {
        double i1 = s1_re[j] * s1_re[j] + s1_im[j] * s1_im[j];
        double i2 = s2_re[j] * s2_re[j] + s2_im[j] * s2_im[j];
        double sum_i = 0.5 * (i1 + i2);
        out->p11[j] = sum_i;
        out->pol_deg[j] = sum_i > 1e-18 ? (i1 - i2) / (i1 + i2) : 0.0;
    }

    out->phase_integral = mie_simd_phase_quadrature(out->p11, sin_t, MIE_NANG, dtheta);
}

int32_t mie_checked_eval_c(double x, double m_re, double m_im, MieResult *out) {
    if (x <= 0.0 || m_re <= 0.0 || m_im < 0.0) {
        mie_throw_domain_err(101);
    }
    bhmie_compute(x, m_re, m_im, out);
    return 0;
}
