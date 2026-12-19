#include "lpc_formant.h"
#include <math.h>

static inline cpx_t cpx_sub(cpx_t a, cpx_t b) {
    return (cpx_t){a.re - b.re, a.im - b.im};
}

static inline cpx_t cpx_mul(cpx_t a, cpx_t b) {
    return (cpx_t){a.re * b.re - a.im * b.im, a.re * b.im + a.im * b.re};
}

static inline cpx_t cpx_div(cpx_t a, cpx_t b) {
    double d = b.re * b.re + b.im * b.im;
    if (d < 1e-24) d = 1e-24;
    return (cpx_t){(a.re * b.re + a.im * b.im) / d,
                   (a.im * b.re - a.re * b.im) / d};
}

/*
 * Evaluates monic LPC polynomial P(z) = z^n + a[1]*z^(n-1) + ... + a[n]
 * via complex Horner's rule.
 */
static cpx_t eval_monic_poly(const double *a, int32_t order, cpx_t z) {
    cpx_t acc = {1.0, 0.0};
    for (int32_t k = 1; k <= order; k++) {
        acc = cpx_mul(acc, z);
        acc.re += a[k];
    }
    return acc;
}

/*
 * Gauss-Seidel Durand-Kerner simultaneous root finder for monic LPC polynomials.
 * Returns number of iterations executed until max |dz| < 1e-8.
 */
int32_t durand_kerner_solve(const double *a_poly, int32_t order, cpx_t *roots_out, int32_t max_iters) {
    /* Asymmetric complex circle seed (0.4 + 0.9i)^k scaled to unit disc interior */
    const cpx_t base = {0.42, 0.87};
    cpx_t cur = {0.88, 0.0};
    for (int32_t k = 0; k < order; k++) {
        roots_out[k] = cur;
        cur = cpx_mul(cur, base);
        double mag = sqrt(cur.re * cur.re + cur.im * cur.im);
        if (mag > 0.96 || mag < 0.35) {
            cur.re = 0.85 * cos(0.51 * (double)(k + 1) + 0.17);
            cur.im = 0.85 * sin(0.51 * (double)(k + 1) + 0.17);
        }
    }

    int32_t iter = 0;
    for (; iter < max_iters; iter++) {
        double max_step = 0.0;
        for (int32_t i = 0; i < order; i++) {
            cpx_t zi = roots_out[i];
            cpx_t pval = eval_monic_poly(a_poly, order, zi);

            cpx_t denom = {1.0, 0.0};
            for (int32_t j = 0; j < order; j++) {
                if (j != i) {
                    denom = cpx_mul(denom, cpx_sub(zi, roots_out[j]));
                }
            }

            cpx_t delta = cpx_div(pval, denom);
            /* Damped update step guard against runaway near multiple roots */
            double step2 = delta.re * delta.re + delta.im * delta.im;
            if (step2 > 0.25) {
                double s = 0.5 / sqrt(step2);
                delta.re *= s;
                delta.im *= s;
                step2 = 0.25;
            }
            roots_out[i] = cpx_sub(zi, delta);
            if (step2 > max_step) {
                max_step = step2;
            }
        }
        if (max_step < 1e-15) {
            iter++;
            break;
        }
    }
    return iter;
}

void extract_sorted_formants(const cpx_t *roots, int32_t order, frame_formants_t *out) {
    formant_pole_t poles[LPC_ORDER];
    int32_t n = 0;

    for (int32_t k = 0; k < order; k++) {
        double re = roots[k].re;
        double im = roots[k].im;
        /* Only upper-half-plane complex conjugate roots correspond to positive freqs */
        if (im <= 1e-5) continue;

        double r = sqrt(re * re + im * im);
        if (r <= 0.15 || r >= 1.02) continue;
        if (r > 0.9999) r = 0.9999;

        double theta = atan2(im, re);
        double freq = (theta * SAMPLE_RATE_HZ) / (2.0 * M_PI);
        double bw = (-log(r) * SAMPLE_RATE_HZ) / M_PI;

        if (freq >= 120.0 && freq <= 4800.0 && bw <= 750.0) {
            poles[n].freq_hz = freq;
            poles[n].bw_hz = bw;
            poles[n].radius = r;
            n++;
        }
    }

    /* Sort extracted poles by ascending resonant frequency */
    for (int32_t i = 1; i < n; i++) {
        formant_pole_t key = poles[i];
        int32_t j = i - 1;
        while (j >= 0 && poles[j].freq_hz > key.freq_hz) {
            poles[j + 1] = poles[j];
            j--;
        }
        poles[j + 1] = key;
    }

    out->num_poles = n;
    for (int32_t m = 0; m < MAX_FORMANTS; m++) {
        if (m < n) {
            out->f_hz[m] = poles[m].freq_hz;
            out->b_hz[m] = poles[m].bw_hz;
        } else {
            out->f_hz[m] = 0.0;
            out->b_hz[m] = 0.0;
        }
    }
}
