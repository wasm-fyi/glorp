#include "lpc_formant.h"
#include <math.h>

void lpc_compute_frame(const double *pcm, int32_t len, double *a_out, double *err_out) {
    double win[FRAME_LEN];
    double r[LPC_ORDER + 1];
    double a[LPC_ORDER + 1];
    double a_prev[LPC_ORDER + 1];

    /* Pre-emphasis (1 - 0.96 z^-1) + Hamming window */
    double prev = pcm[0];
    for (int32_t i = 0; i < len; i++) {
        double pre = (i == 0) ? pcm[0] * 0.04 : (pcm[i] - 0.96 * prev);
        prev = pcm[i];
        double w = 0.54 - 0.46 * cos((2.0 * M_PI * (double)i) / (double)(len - 1));
        win[i] = pre * w;
    }

    /* Autocorrelation R[0..LPC_ORDER] */
    for (int32_t lag = 0; lag <= LPC_ORDER; lag++) {
        double acc = 0.0;
        for (int32_t i = 0; i < len - lag; i++) {
            acc += win[i] * win[i + lag];
        }
        r[lag] = acc;
    }

    /* White-noise floor diagonal loading for numerical conditioning */
    r[0] = r[0] * 1.0001 + 1e-9;

    for (int32_t k = 0; k <= LPC_ORDER; k++) {
        a[k] = 0.0;
        a_prev[k] = 0.0;
    }
    a[0] = 1.0;
    a_prev[0] = 1.0;

    double err = r[0];
    for (int32_t m = 1; m <= LPC_ORDER; m++) {
        double num = r[m];
        for (int32_t j = 1; j < m; j++) {
            num += a_prev[j] * r[m - j];
        }
        double km = -num / err;
        if (km > 0.998) km = 0.998;
        if (km < -0.998) km = -0.998;

        a[m] = km;
        for (int32_t j = 1; j < m; j++) {
            a[j] = a_prev[j] + km * a_prev[m - j];
        }
        err = err * (1.0 - km * km);
        if (err < 1e-12) err = 1e-12;

        for (int32_t j = 0; j <= m; j++) {
            a_prev[j] = a[j];
        }
    }

    for (int32_t k = 0; k <= LPC_ORDER; k++) {
        a_out[k] = a[k];
    }
    *err_out = err;
}
