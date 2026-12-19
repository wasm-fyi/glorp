#include "tns.h"
#include <math.h>

static float fast_asinf(float x) {
    if (x > 0.99999f) x = 0.99999f;
    if (x < -0.99999f) x = -0.99999f;
    return (float)atan2((double)x, sqrt(1.0 - (double)x * (double)x));
}

/*
 * Standard MPEG-4 AAC Levinson-Durbin Toeplitz solver.
 * Returns 0 on success, -1 if energy collapses or reflection |k_m| >= 0.998 (unstable).
 */
int tns_solve_levinson(const float *r, int order, float *refl_out, float *lpc_out, float *pred_gain_out) {
    if (order <= 0 || order > TNS_MAX_ORDER || r[0] <= 1e-12f) {
        return -1;
    }

    float a[TNS_MAX_ORDER + 1];
    float a_next[TNS_MAX_ORDER + 1];
    for (int i = 0; i <= TNS_MAX_ORDER; i++) {
        a[i] = 0.0f;
        a_next[i] = 0.0f;
    }
    a[0] = 1.0f;
    float err = r[0];

    for (int m = 1; m <= order; m++) {
        float acc = r[m];
        for (int j = 1; j < m; j++) {
            acc += a[j] * r[m - j];
        }
        if (err <= 1e-12f) {
            return -2;
        }
        float k = -acc / err;
        if (fabsf(k) >= 0.998f || isnan(k)) {
            return -3;
        }
        refl_out[m - 1] = k;

        a_next[0] = 1.0f;
        for (int j = 1; j < m; j++) {
            a_next[j] = a[j] + k * a[m - j];
        }
        a_next[m] = k;
        for (int j = 0; j <= m; j++) {
            a[j] = a_next[j];
        }
        err *= (1.0f - k * k);
        if (err <= 1e-15f) {
            return -4;
        }
    }

    for (int j = 0; j <= order; j++) {
        lpc_out[j] = a[j];
    }
    *pred_gain_out = r[0] / err;
    return 0;
}

/*
 * AAC companded uniform quantizer in arcsine reflection domain (coef_res = 3 or 4).
 */
void tns_quantize_refl(const float *refl_in, int order, int res_bits, int *q_out, float *refl_deq) {
    const float iqfac = ((float)(1 << (res_bits - 1)) - 0.5f) / ((float)M_PI * 0.5f);
    const float iqfac_m = ((float)(1 << (res_bits - 1)) + 0.5f) / ((float)M_PI * 0.5f);
    const int q_max = (1 << (res_bits - 1)) - 1;
    const int q_min = -(1 << (res_bits - 1));

    for (int i = 0; i < order; i++) {
        float ang = fast_asinf(refl_in[i]);
        float scale = (ang >= 0.0f) ? iqfac : iqfac_m;
        int q = (int)floorf(ang * scale + 0.5f);
        if (q > q_max) q = q_max;
        if (q < q_min) q = q_min;
        q_out[i] = q;

        float inv_scale = (q >= 0) ? (1.0f / iqfac) : (1.0f / iqfac_m);
        float dq = sinf((float)q * inv_scale);
        if (dq > 0.995f) dq = 0.995f;
        if (dq < -0.995f) dq = -0.995f;
        refl_deq[i] = dq;
    }
}

/*
 * Step-up recursion: reflection coefficients k[0..order-1] -> direct-form LPC a[0..order]
 */
void tns_step_up(const float *refl, int order, float *lpc_out) {
    float a[TNS_MAX_ORDER + 1];
    float b[TNS_MAX_ORDER + 1];
    a[0] = 1.0f;
    for (int m = 1; m <= order; m++) {
        float k = refl[m - 1];
        b[0] = 1.0f;
        for (int j = 1; j < m; j++) {
            b[j] = a[j] + k * a[m - j];
        }
        b[m] = k;
        for (int j = 0; j <= m; j++) {
            a[j] = b[j];
        }
    }
    for (int j = 0; j <= order; j++) {
        lpc_out[j] = a[j];
    }
}

/*
 * TNS encoder analysis filter (all-zero FIR across MDCT frequency bins):
 *   y[n] = x[n] + sum_{k=1..order} a[k] * x[n - dir*k]
 */
void tns_apply_analysis_fir(float *spec, int start_bin, int stop_bin, int direction, const float *lpc, int order) {
    if (order <= 0 || stop_bin <= start_bin) return;
    float state[TNS_MAX_ORDER];
    for (int k = 0; k < TNS_MAX_ORDER; k++) state[k] = 0.0f;

    int idx = (direction >= 0) ? start_bin : (stop_bin - 1);
    int step = (direction >= 0) ? 1 : -1;
    int count = stop_bin - start_bin;

    for (int i = 0; i < count; i++) {
        float x = spec[idx];
        float y = x;
        for (int k = 1; k <= order; k++) {
            y += lpc[k] * state[k - 1];
        }
        for (int k = order - 1; k >= 1; k--) {
            state[k] = state[k - 1];
        }
        state[0] = x;
        spec[idx] = y;
        idx += step;
    }
}

/*
 * TNS decoder synthesis filter (all-pole IIR across MDCT frequency bins):
 *   x[n] = y[n] - sum_{k=1..order} a[k] * x[n - dir*k]
 */
void tns_apply_synthesis_iir(float *spec, int start_bin, int stop_bin, int direction, const float *lpc, int order) {
    if (order <= 0 || stop_bin <= start_bin) return;
    float state[TNS_MAX_ORDER];
    for (int k = 0; k < TNS_MAX_ORDER; k++) state[k] = 0.0f;

    int idx = (direction >= 0) ? start_bin : (stop_bin - 1);
    int step = (direction >= 0) ? 1 : -1;
    int count = stop_bin - start_bin;

    for (int i = 0; i < count; i++) {
        float y = spec[idx];
        float x = y;
        for (int k = 1; k <= order; k++) {
            x -= lpc[k] * state[k - 1];
        }
        for (int k = order - 1; k >= 1; k--) {
            state[k] = state[k - 1];
        }
        state[0] = x;
        spec[idx] = x;
        idx += step;
    }
}

/* C callbacks invoked via typed-function-references (call_ref) and try_table/throw in WAT */
int tns_kernel_long_fwd(int spec_ptr, int filter_ptr, int direction) {
    float *spec = (float *)(uintptr_t)spec_ptr;
    TnsFilter *f = (TnsFilter *)(uintptr_t)filter_ptr;
    tns_apply_analysis_fir(spec, f->start_bin, f->stop_bin, direction, f->lpc, f->order);
    return f->stop_bin - f->start_bin;
}

int tns_kernel_short_fwd(int spec_ptr, int filter_ptr, int direction) {
    float *spec = (float *)(uintptr_t)spec_ptr;
    TnsFilter *f = (TnsFilter *)(uintptr_t)filter_ptr;
    int ord = (f->order > 8) ? 8 : f->order;
    tns_apply_analysis_fir(spec, f->start_bin, f->stop_bin, direction, f->lpc, ord);
    return (f->stop_bin - f->start_bin) + ord;
}

int tns_kernel_inv_synth(int spec_ptr, int filter_ptr, int direction) {
    float *spec = (float *)(uintptr_t)spec_ptr;
    TnsFilter *f = (TnsFilter *)(uintptr_t)filter_ptr;
    tns_apply_synthesis_iir(spec, f->start_bin, f->stop_bin, direction, f->lpc, f->order);
    return f->stop_bin - f->start_bin;
}

int tns_checked_levinson_c(int r_ptr, int filter_ptr, int order) {
    const float *r = (const float *)(uintptr_t)r_ptr;
    TnsFilter *f = (TnsFilter *)(uintptr_t)filter_ptr;
    float refl_raw[TNS_MAX_ORDER];
    float lpc_raw[TNS_MAX_ORDER + 1];
    float gain = 1.0f;
    int rc = tns_solve_levinson(r, order, refl_raw, lpc_raw, &gain);
    if (rc != 0) {
        /* Trigger Wasm 3.0 exception throw caught by try_table in tns_exn_dispatch.wat */
        tns_throw_unstable(rc);
    }
    f->order = order;
    f->pred_gain = gain;
    if (gain > 1.35f) {
        f->active = 1;
        tns_quantize_refl(refl_raw, order, f->coef_res, f->q_coef, f->refl);
        tns_step_up(f->refl, order, f->lpc);
    } else {
        f->active = 0;
        f->order = 0;
        f->lpc[0] = 1.0f;
    }
    return f->active;
}
