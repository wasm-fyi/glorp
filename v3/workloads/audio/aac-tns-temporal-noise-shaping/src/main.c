#include "tns.h"
#include "glorp_shim.h"
#define XXH_INLINE_ALL
#include "xxhash.h"
#include <math.h>
#include <string.h>

static void compute_spectral_autocorr(const float *spec, int start_bin, int stop_bin, int order, float *r_out) {
    for (int lag = 0; lag <= order; lag++) {
        double acc = 0.0;
        for (int i = start_bin; i < stop_bin - lag; i++) {
            acc += (double)spec[i] * (double)spec[i + lag];
        }
        r_out[lag] = (float)acc;
    }
    /* Tiny lag-0 noise floor per MPEG-4 AAC encoder reference */
    r_out[0] *= 1.0005f;
}

static void quantize_mdct_bins(float *spec, int num_bins, float step) {
    float inv_step = 1.0f / step;
    for (int i = 0; i < num_bins; i++) {
        float v = spec[i] * inv_step;
        float sgn = (v >= 0.0f) ? 1.0f : -1.0f;
        float av = fabsf(v);
        /* AAC non-uniform x^(3/4) scalar quantizer approximation */
        int q = (int)floorf(powf(av, 0.75f) + 0.4054f);
        float dq = sgn * powf((float)q, 4.0f / 3.0f) * step;
        spec[i] = dq;
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    mdct_init_tables();

    uint64_t digest = glorp_fnv1a64_init();
    float *pcm = (float *)glorp_malloc(sizeof(float) * AAC_LONG_N);
    float *win = (float *)glorp_malloc(sizeof(float) * AAC_LONG_N);
    float *mdct_long = (float *)glorp_malloc(sizeof(float) * AAC_LONG_BINS);
    float *rec_long = (float *)glorp_malloc(sizeof(float) * AAC_LONG_N);
    float *ola_prev = (float *)glorp_calloc(AAC_LONG_BINS, sizeof(float));
    float *ola_out = (float *)glorp_malloc(sizeof(float) * AAC_LONG_BINS);

    const int num_frames = 14;
    for (int frame = 0; frame < num_frames; frame++) {
        synth_percussive_frame(pcm, frame, AAC_LONG_N);

        if ((frame & 1) == 0) {
            /* Long 2048-sample KBD-windowed frame with dual-band 12-order TNS */
            apply_kbd_window(pcm, win, AAC_LONG_N);
            mdct_forward(win, mdct_long, AAC_LONG_N);

            TnsFilter f_mid;
            memset(&f_mid, 0, sizeof(f_mid));
            f_mid.start_bin = 24;
            f_mid.stop_bin = 480;
            f_mid.direction = 1;
            f_mid.coef_res = 4;

            float r[TNS_MAX_ORDER + 1];
            compute_spectral_autocorr(mdct_long, f_mid.start_bin, f_mid.stop_bin, TNS_MAX_ORDER, r);
            int status = tns_try_levinson_or_fallback((int)(uintptr_t)r, (int)(uintptr_t)&f_mid, TNS_MAX_ORDER);
            digest = glorp_fnv1a64_u64(digest, (uint64_t)(int64_t)status);

            if (f_mid.active) {
                int ops = tns_run_kernel_ref(0, (int)(uintptr_t)mdct_long, (int)(uintptr_t)&f_mid, f_mid.direction);
                digest = glorp_fnv1a64_u64(digest, (uint64_t)(int64_t)ops);
            }

            quantize_mdct_bins(mdct_long, AAC_LONG_BINS, 0.0025f);

            if (f_mid.active) {
                int ops = tns_run_kernel_ref(2, (int)(uintptr_t)mdct_long, (int)(uintptr_t)&f_mid, f_mid.direction);
                digest = glorp_fnv1a64_u64(digest, (uint64_t)(int64_t)ops);
            }

            mdct_inverse(mdct_long, rec_long, AAC_LONG_N);
            apply_kbd_window(rec_long, win, AAC_LONG_N);
            for (int i = 0; i < AAC_LONG_BINS; i++) {
                ola_out[i] = ola_prev[i] + win[i];
                ola_prev[i] = win[i + AAC_LONG_BINS];
            }
            uint64_t h = XXH64(ola_out, sizeof(float) * AAC_LONG_BINS, (uint64_t)frame);
            digest = glorp_fnv1a64_u64(digest, h);
        } else {
            /* 8x256 short transient sub-blocks with 8-order TNS per sub-block */
            float short_win[AAC_SHORT_N];
            float mdct_short[AAC_SHORT_BINS];
            float rec_short[AAC_SHORT_N];

            for (int w = 0; w < AAC_SHORT_WINDOWS; w++) {
                int off = 448 + w * AAC_SHORT_BINS;
                apply_sine_window(pcm + off, short_win, AAC_SHORT_N);
                mdct_forward(short_win, mdct_short, AAC_SHORT_N);

                TnsFilter f_sh;
                memset(&f_sh, 0, sizeof(f_sh));
                f_sh.start_bin = 8;
                f_sh.stop_bin = 112;
                f_sh.direction = (w & 1) ? -1 : 1;
                f_sh.coef_res = 3;

                float r[TNS_MAX_ORDER + 1];
                compute_spectral_autocorr(mdct_short, f_sh.start_bin, f_sh.stop_bin, 8, r);
                int status = tns_try_levinson_or_fallback((int)(uintptr_t)r, (int)(uintptr_t)&f_sh, 8);
                digest = glorp_fnv1a64_u64(digest, (uint64_t)(int64_t)status);

                if (f_sh.active) {
                    (void)tns_run_kernel_ref(1, (int)(uintptr_t)mdct_short, (int)(uintptr_t)&f_sh, f_sh.direction);
                }

                quantize_mdct_bins(mdct_short, AAC_SHORT_BINS, 0.0035f);

                if (f_sh.active) {
                    (void)tns_run_kernel_ref(2, (int)(uintptr_t)mdct_short, (int)(uintptr_t)&f_sh, f_sh.direction);
                }

                mdct_inverse(mdct_short, rec_short, AAC_SHORT_N);
                apply_sine_window(rec_short, short_win, AAC_SHORT_N);
                uint64_t h = XXH64(short_win, sizeof(float) * AAC_SHORT_N, (uint64_t)(frame * 16 + w));
                digest = glorp_fnv1a64_u64(digest, h);
            }
        }
    }

    /* Deliberate singular Toeplitz stress probe exercising Wasm 3.0 try_table/throw fallback */
    float bad_r[TNS_MAX_ORDER + 1];
    for (int i = 0; i <= TNS_MAX_ORDER; i++) bad_r[i] = 1.0f;
    TnsFilter bad_f;
    memset(&bad_f, 0, sizeof(bad_f));
    int bad_rc = tns_try_levinson_or_fallback((int)(uintptr_t)bad_r, (int)(uintptr_t)&bad_f, TNS_MAX_ORDER);
    digest = glorp_fnv1a64_u64(digest, (uint64_t)(int64_t)bad_rc);

    return digest;
}
