#include "glorp_shim.h"
#include "kiss_fft.h"
#include <math.h>
#include <stdint.h>

enum { Transform = 512, Frame = 256 };
static kiss_fft_cpx time_a[Transform];
static kiss_fft_cpx time_b[Transform];
static kiss_fft_cpx spectrum_a[Transform];
static kiss_fft_cpx spectrum_b[Transform];
static kiss_fft_cpx inverse_time[Transform];

static int digest_value(int digest, int value) {
    return (31 * digest + value) % 16777213;
}

#if FIXTURE == 1
static int vibration_peaks(kiss_fft_cfg forward) {
    int digest = 17;
    for (int frame = 0; frame < 144; frame++) {
        int shaft = 7 + (frame * 23 + frame / 11 * 17) % 69;
        int mesh = shaft * 2 + 11 + frame % 17;
        for (int sample = 0; sample < Transform; sample++) {
            double phase = 6.2831853071795864769 * sample / Transform;
            double noise = (sample * 61 + frame * 23) % 37 - 18;
            time_a[sample].r = (float)((frame % 3 == 1 ? 660 : 1200) * sin(shaft * phase)
                + (frame % 3 == 1 ? 1200 : 660) * sin(mesh * phase)
                + 190 * cos(3 * phase) + noise);
            time_a[sample].i = 0.0f;
        }
        kiss_fft(forward, time_a, spectrum_a);
        float strongest = -1.0f;
        float runner_up = -1.0f;
        int first = 0;
        int second = 0;
        for (int bin = 1; bin < Transform / 2; bin++) {
            float re = spectrum_a[bin].r;
            float im = spectrum_a[bin].i;
            float energy = re * re + im * im;
            if (energy > strongest) {
                runner_up = strongest;
                second = first;
                strongest = energy;
                first = bin;
            } else if (energy > runner_up) {
                runner_up = energy;
                second = bin;
            }
        }
        digest = digest_value(digest, first);
        digest = digest_value(digest, second);
    }
    return digest;
}
#endif

#if FIXTURE == 2
static int sample_value(int block, int offset) {
    return (offset * 47 + block * 89 + offset / 13 * (31 + block)) % 257 - 128;
}

static int overlap_add(kiss_fft_cfg forward, kiss_fft_cfg inverse) {
    static const int equalizer[] = {3, 11, 17, 4, -5, -3, 1};
    int tail[6] = {0};
    int digest = 17;
    __builtin_memset(time_b, 0, sizeof(time_b));
    for (int i = 0; i < 7; i++) time_b[i].r = (float)equalizer[i];
    kiss_fft(forward, time_b, spectrum_b);
    for (int block = 0; block < 192; block++) {
        // Pad each short frame before convolution to keep the overlap linear.
        __builtin_memset(time_a, 0, sizeof(time_a));
        for (int i = 0; i < Frame; i++) time_a[i].r = (float)sample_value(block, i);
        kiss_fft(forward, time_a, spectrum_a);
        for (int bin = 0; bin < Transform; bin++) {
            float ar = spectrum_a[bin].r;
            float ai = spectrum_a[bin].i;
            float br = spectrum_b[bin].r;
            float bi = spectrum_b[bin].i;
            time_a[bin].r = ar * br - ai * bi;
            time_a[bin].i = ar * bi + ai * br;
        }
        kiss_fft(inverse, time_a, inverse_time);
        for (int i = 0; i < Frame + 6; i++) {
            float filtered = inverse_time[i].r * (1.0f / Transform);
            int rounded = (int)(filtered + (filtered < 0.0f ? -0.5f : 0.5f));
            if (i < 6) rounded += tail[i];
            if (i < Frame) digest = digest_value(digest, rounded + 25000);
            else tail[i - Frame] = rounded;
        }
    }
    return digest;
}
#endif

#if FIXTURE == 3
static float signal[Transform];

static int correlation_delay(kiss_fft_cfg forward, kiss_fft_cfg inverse) {
    int digest = 17;
    for (int frame = 0; frame < 96; frame++) {
        uint32_t sample = 374761393u + (uint32_t)frame * 3701u;
        int direct = 9 + frame * 67 % 191;
        int echo = direct + 9 + (frame * 13) % 71;
        for (int i = 0; i < Transform; i++) {
            sample = sample * 1664525u + 1013904223u;
            signal[i] = (float)((int)(sample >> 25) - 64);
        }
        for (int i = 0; i < Transform; i++) {
            time_a[i].r = signal[i];
            time_a[i].i = 0.0f;
            time_b[i].r = 5.0f * signal[(i - direct + Transform) % Transform]
                        + signal[(i - echo + Transform) % Transform];
            time_b[i].i = 0.0f;
        }
        kiss_fft(forward, time_a, spectrum_a);
        kiss_fft(forward, time_b, spectrum_b);
        for (int i = 0; i < Transform; i++) {
            float ar = spectrum_a[i].r;
            float ai = spectrum_a[i].i;
            float br = spectrum_b[i].r;
            float bi = spectrum_b[i].i;
            time_a[i].r = ar * br + ai * bi;
            time_a[i].i = ar * bi - ai * br;
        }
        kiss_fft(inverse, time_a, inverse_time);
        int delay = 0;
        for (int i = 1; i < Transform / 2; i++) {
            if (inverse_time[i].r > inverse_time[delay].r) delay = i;
        }
        digest = digest_value(digest, delay);
    }
    return digest;
}
#endif

int benchmark(void) {
    glorp_heap_reset();
    kiss_fft_cfg forward = kiss_fft_alloc(Transform, 0, 0, 0);
    if (forward == 0) __builtin_trap();
#if FIXTURE == 1
    return vibration_peaks(forward);
#else
    kiss_fft_cfg inverse = kiss_fft_alloc(Transform, 1, 0, 0);
    if (inverse == 0) __builtin_trap();
#if FIXTURE == 2
    return overlap_add(forward, inverse);
#else
    return correlation_delay(forward, inverse);
#endif
#endif
}
