#include "tns.h"
#include "kiss_fft.h"
#include "glorp_shim.h"
#include <math.h>

static float *g_kbd_long = NULL;
static float *g_sine_short = NULL;

static float bessel_i0(float x) {
    float sum = 1.0f;
    float term = 1.0f;
    float x2 = 0.25f * x * x;
    for (int k = 1; k <= 18; k++) {
        term *= x2 / (float)(k * k);
        sum += term;
    }
    return sum;
}

void mdct_init_tables(void) {
    g_kbd_long = (float *)glorp_malloc(sizeof(float) * AAC_LONG_N);
    g_sine_short = (float *)glorp_malloc(sizeof(float) * AAC_SHORT_N);

    /* Kaiser-Bessel Derived (KBD) window with alpha=4.0 for long AAC blocks */
    const int half_long = AAC_LONG_N / 2;
    const float alpha_pi = 4.0f * (float)M_PI;
    const float denom = bessel_i0(alpha_pi);
    float *cumsum = (float *)glorp_malloc(sizeof(float) * (size_t)(half_long + 1));
    float acc = 0.0f;
    for (int n = 0; n <= half_long; n++) {
        float t = (2.0f * (float)n / (float)half_long) - 1.0f;
        float arg = alpha_pi * sqrtf(fabsf(1.0f - t * t));
        acc += bessel_i0(arg) / denom;
        cumsum[n] = acc;
    }
    float total = cumsum[half_long];
    for (int n = 0; n < half_long; n++) {
        float w = sqrtf(cumsum[n] / total);
        g_kbd_long[n] = w;
        g_kbd_long[AAC_LONG_N - 1 - n] = w;
    }
    glorp_free(cumsum);

    /* Sine window for 256-sample short AAC blocks */
    for (int n = 0; n < AAC_SHORT_N; n++) {
        g_sine_short[n] = sinf(((float)M_PI / (float)AAC_SHORT_N) * ((float)n + 0.5f));
    }
}

void apply_kbd_window(const float *in, float *out, int n) {
    (void)n;
    for (int i = 0; i < AAC_LONG_N; i++) {
        out[i] = in[i] * g_kbd_long[i];
    }
}

void apply_sine_window(const float *in, float *out, int n) {
    (void)n;
    for (int i = 0; i < AAC_SHORT_N; i++) {
        out[i] = in[i] * g_sine_short[i];
    }
}

/*
 * Exact MDCT-IV via N/4-point complex kiss_fft with pre/post twiddle modulation.
 * n_time must be divisible by 4 (2048 for long, 256 for short).
 */
void mdct_forward(const float *time_win, float *mdct_out, int n_time) {
    const int n4 = n_time / 4;
    const int n2 = n_time / 2;
    const float angle_step = (float)(2.0 * M_PI) / (float)n_time;
    const float scale = 2.0f / (float)n2;

    kiss_fft_cfg cfg = kiss_fft_alloc(n4, 0, NULL, NULL);
    kiss_fft_cpx *in_c = (kiss_fft_cpx *)glorp_malloc(sizeof(kiss_fft_cpx) * (size_t)n4);
    kiss_fft_cpx *out_c = (kiss_fft_cpx *)glorp_malloc(sizeof(kiss_fft_cpx) * (size_t)n4);

    for (int k = 0; k < n4; k++) {
        float x0 = time_win[3 * n4 - 1 - 2 * k] + time_win[3 * n4 + 2 * k];
        if (2 * k >= n4) {
            x0 = time_win[2 * k - n4] - time_win[3 * n4 - 1 - 2 * k];
        } else {
            x0 = -time_win[3 * n4 - 1 - 2 * k] - time_win[3 * n4 + 2 * k];
        }
        float x1;
        if (2 * k < n4) {
            x1 = time_win[n4 + 2 * k] - time_win[n4 - 1 - 2 * k];
        } else {
            x1 = time_win[n4 + 2 * k] + time_win[5 * n4 - 1 - 2 * k];
        }
        float theta = angle_step * ((float)k + 0.125f);
        float c = cosf(theta);
        float s = sinf(theta);
        in_c[k].r = x0 * c + x1 * s;
        in_c[k].i = x1 * c - x0 * s;
    }

    kiss_fft(cfg, in_c, out_c);

    for (int k = 0; k < n4; k++) {
        float theta = angle_step * ((float)k + 0.125f);
        float c = cosf(theta);
        float s = sinf(theta);
        float yr = (out_c[k].r * c + out_c[k].i * s) * scale;
        float yi = (out_c[k].i * c - out_c[k].r * s) * scale;
        mdct_out[2 * k] = yr;
        mdct_out[n2 - 1 - 2 * k] = -yi;
    }

    glorp_free(out_c);
    glorp_free(in_c);
    KISS_FFT_FREE(cfg);
}

void mdct_inverse(const float *mdct_in, float *time_win_out, int n_time) {
    const int n4 = n_time / 4;
    const int n2 = n_time / 2;
    const float angle_step = (float)(2.0 * M_PI) / (float)n_time;

    kiss_fft_cfg cfg = kiss_fft_alloc(n4, 0, NULL, NULL);
    kiss_fft_cpx *in_c = (kiss_fft_cpx *)glorp_malloc(sizeof(kiss_fft_cpx) * (size_t)n4);
    kiss_fft_cpx *out_c = (kiss_fft_cpx *)glorp_malloc(sizeof(kiss_fft_cpx) * (size_t)n4);

    for (int k = 0; k < n4; k++) {
        float yr = mdct_in[2 * k];
        float yi = -mdct_in[n2 - 1 - 2 * k];
        float theta = angle_step * ((float)k + 0.125f);
        float c = cosf(theta);
        float s = sinf(theta);
        in_c[k].r = yr * c + yi * s;
        in_c[k].i = yi * c - yr * s;
    }

    kiss_fft(cfg, in_c, out_c);

    for (int k = 0; k < n4; k++) {
        float theta = angle_step * ((float)k + 0.125f);
        float c = cosf(theta);
        float s = sinf(theta);
        float xr = (out_c[k].r * c + out_c[k].i * s) * 0.5f * (float)n2;
        float xi = (out_c[k].i * c - out_c[k].r * s) * 0.5f * (float)n2;

        if (2 * k < n4) {
            time_win_out[3 * n4 - 1 - 2 * k] = -xr;
            time_win_out[3 * n4 + 2 * k] = -xr;
            time_win_out[n4 + 2 * k] = xi;
            time_win_out[n4 - 1 - 2 * k] = -xi;
        } else {
            time_win_out[2 * k - n4] = xr;
            time_win_out[3 * n4 - 1 - 2 * k] = -xr;
            time_win_out[n4 + 2 * k] = xi;
            time_win_out[5 * n4 - 1 - 2 * k] = xi;
        }
    }

    glorp_free(out_c);
    glorp_free(in_c);
    KISS_FFT_FREE(cfg);
}

/*
 * Synthesize realistic acoustic test signals:
 * - Even frames: harmonic Rhodes/marimba chord sustain
 * - Odd frames: sharp castanet/snare percussive transient bursts (ideal for TNS!)
 */
void synth_percussive_frame(float *pcm, int frame_idx, int total_samples) {
    uint64_t rng = 0x9e3779b97f4a7c15ULL ^ ((uint64_t)frame_idx * 0xbf58476d1ce4e5b9ULL);
    int attack_pos = (frame_idx % 2 == 1) ? (total_samples * 5) / 8 : (total_samples * 3) / 4;

    for (int i = 0; i < total_samples; i++) {
        float t = (float)i / 48000.0f;
        /* Harmonic tonal bed */
        float tonal = 0.22f * sinf(2.0f * (float)M_PI * 220.0f * t)
                    + 0.14f * sinf(2.0f * (float)M_PI * 440.0f * t + 0.3f)
                    + 0.08f * sinf(2.0f * (float)M_PI * 1320.0f * t);

        /* Sharp exponential transient impulse */
        float burst = 0.0f;
        if (i >= attack_pos) {
            int dt = i - attack_pos;
            float env = expf(-(float)dt / 42.0f);
            float noise = ((float)(int32_t)(glorp_splitmix64(&rng) >> 40) / 8388608.0f) - 1.0f;
            float click = sinf(2.0f * (float)M_PI * 3650.0f * ((float)dt / 48000.0f));
            burst = env * (0.78f * noise + 0.55f * click);
        }
        pcm[i] = tonal + burst;
    }
}
