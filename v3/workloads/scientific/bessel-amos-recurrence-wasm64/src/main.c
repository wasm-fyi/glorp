#include "bessel.h"
#include "glorp_shim.h"
#define XXH_STATIC_LINKING_ONLY
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

static int verify_wronskians(void) {
    static const double xs[7] = { 0.25, 1.15, 2.40, 5.75, 11.3, 19.8, 34.5 };
    double J[BESSEL_MAX_N + 1];
    double Y[BESSEL_MAX_N + 1];
    double I[BESSEL_MAX_N + 1];
    double K[BESSEL_MAX_N + 1];

    const int nmax = 12;
    for (int i = 0; i < 7; i++) {
        double x = xs[i];
        bessel_jy_seq(nmax, x, J, Y);
        bessel_ik_seq(nmax, x, I, K);

        double w_jy_expected = 2.0 / (M_PI * x);
        double w_ik_expected = 1.0 / x;

        for (int n = 0; n < nmax; n++) {
            double w_jy = J[n + 1] * Y[n] - J[n] * Y[n + 1];
            if (fabs(w_jy - w_jy_expected) > 1.0e-11 * (1.0 + fabs(w_jy_expected))) {
                return 0;
            }
            double w_ik = I[n] * K[n + 1] + I[n + 1] * K[n];
            if (fabs(w_ik - w_ik_expected) > 1.0e-11 * (1.0 + fabs(w_ik_expected))) {
                return 0;
            }
        }

        /* Cross-check Miller J/Y vs Hankel asymptotics for large x */
        if (x >= 30.0) {
            for (int n = 0; n <= 8; n++) {
                double jh, yh;
                bessel_jy_hankel(n, x, &jh, &yh);
                if (fabs(jh - J[n]) > 1.0e-12 || fabs(yh - Y[n]) > 1.0e-12) {
                    return 0;
                }
            }
        }
    }
    return 1;
}

static int64_t qf64(double v, double scale) {
    if (v > 1e9) v = 1e9;
    if (v < -1e9) v = -1e9;
    double s = v * scale;
    return (int64_t)(s >= 0.0 ? s + 0.5 : s - 0.5);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_wronskians()) {
        return 0xDEAD000100000001ULL;
    }

    XXH64_state_t hasher;
    XXH64_reset(&hasher, 0x42455353454C4A59ULL);

    double J[BESSEL_MAX_N + 1];
    double Y[BESSEL_MAX_N + 1];
    double I[BESSEL_MAX_N + 1];
    double K[BESSEL_MAX_N + 1];

    const int nmax = 20;
    for (int k = 1; k <= 48; k++) {
        double x = 0.25 + 0.85 * (double)k;
        bessel_jy_seq(nmax, x, J, Y);
        bessel_ik_seq(nmax, x, I, K);

        for (int n = 0; n <= nmax; n++) {
            int64_t rec[4] = {
                qf64(J[n], 1048576.0),
                qf64(Y[n], 1048576.0),
                qf64(I[n], 65536.0),
                qf64(K[n], 1048576.0)
            };
            XXH64_update(&hasher, rec, sizeof(rec));
        }

        if (x >= 25.0) {
            double jh, yh;
            for (int n = 0; n <= 8; n++) {
                bessel_jy_hankel(n, x, &jh, &yh);
                int64_t hrec[2] = { qf64(jh, 1048576.0), qf64(yh, 1048576.0) };
                XXH64_update(&hasher, hrec, sizeof(hrec));
            }
        }
    }

    return (uint64_t)XXH64_digest(&hasher);
}
