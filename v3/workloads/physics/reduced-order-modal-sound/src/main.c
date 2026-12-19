#include "modal_sound.h"
#include "kiss_fftr.h"
#include "xxhash.h"

static inline int64_t q_f64(double v, double scale) {
    double s = v * scale;
    return (int64_t)(s >= 0.0 ? s + 0.5 : s - 0.5);
}

static void analyze_spectrum(
    kiss_fftr_cfg cfg,
    const float* pcm,
    int32_t offset,
    int64_t* out_vals,
    int* out_idx
) {
    float* win = (float*)glorp_malloc(sizeof(float) * FFT_N);
    kiss_fft_cpx* spec = (kiss_fft_cpx*)glorp_malloc(sizeof(kiss_fft_cpx) * (FFT_N / 2 + 1));

    for (int i = 0; i < FFT_N; i++) {
        float w = 0.5f * (1.0f - cosf(2.0f * (float)M_PI * (float)i / (float)(FFT_N - 1)));
        win[i] = pcm[offset + i] * w;
    }
    kiss_fftr(cfg, win, spec);

    double sum_mag = 0.0;
    double weighted_bin = 0.0;
    double peak_mag = -1.0;
    int32_t peak_bin = 0;

    for (int k = 1; k <= FFT_N / 2; k++) {
        double re = (double)spec[k].r;
        double im = (double)spec[k].i;
        double mag = sqrt(re * re + im * im);
        sum_mag += mag;
        weighted_bin += (double)k * mag;
        if (mag > peak_mag) {
            peak_mag = mag;
            peak_bin = k;
        }
    }
    double centroid = (sum_mag > 1e-9) ? (weighted_bin / sum_mag) : 0.0;
    out_vals[(*out_idx)++] = (int64_t)peak_bin;
    out_vals[(*out_idx)++] = q_f64(peak_mag, 1e3);
    out_vals[(*out_idx)++] = q_f64(centroid, 1e4);
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    modal_v3_reset();

    ModalBank* bank = (ModalBank*)glorp_malloc(sizeof(ModalBank));
    float* pcm = (float*)glorp_malloc(sizeof(float) * FRAME_LEN);
    kiss_fftr_cfg fft_cfg = kiss_fftr_alloc(FFT_N, 0, NULL, NULL);

    int64_t* digest_buf = (int64_t*)glorp_malloc(sizeof(int64_t) * 2048);
    int d_idx = 0;

    // 1. Steel bell multi-bounce clang sequence
    init_modal_bank(bank, MAT_STEEL_BELL);
    ContactEvent clang_ev[4] = {
        {EXCITE_HERTZ, 0, 16,   44,   0.045f, 28.0f},
        {EXCITE_HERTZ, 2, 720,  744,  0.028f, 24.0f},
        {EXCITE_HERTZ, 1, 1650, 1672, 0.018f, 22.0f},
        {EXCITE_HERTZ, 3, 2800, 2820, 0.012f, 20.0f},
    };
    synthesize_events(bank, clang_ev, 4, pcm, FRAME_LEN);
    analyze_spectrum(fft_cfg, pcm, 64, digest_buf, &d_idx);
    analyze_spectrum(fft_cfg, pcm, 1800, digest_buf, &d_idx);
    for (int i = 0; i < FRAME_LEN; i += 32) {
        digest_buf[d_idx++] = q_f64((double)pcm[i], 1e5);
    }

    // 2. Aluminum plate stick-slip friction scrape
    init_modal_bank(bank, MAT_ALUMINUM_PLATE);
    ContactEvent scrape_ev[3] = {
        {EXCITE_SCRAPE, 1, 32,   1600, 0.022f, 29.0f},
        {EXCITE_SCRAPE, 2, 1200, 3200, 0.026f, 23.0f},
        {EXCITE_HERTZ,  0, 2200, 2224, 0.015f, 24.0f},
    };
    synthesize_events(bank, scrape_ev, 3, pcm, FRAME_LEN);
    analyze_spectrum(fft_cfg, pcm, 512, digest_buf, &d_idx);
    analyze_spectrum(fft_cfg, pcm, 2048, digest_buf, &d_idx);
    for (int i = 0; i < FRAME_LEN; i += 32) {
        digest_buf[d_idx++] = q_f64((double)pcm[i], 1e5);
    }

    // 3. Glass rod brittle shatter cascade
    init_modal_bank(bank, MAT_GLASS_ROD);
    ContactEvent shatter_ev[8] = {
        {EXCITE_HERTZ,   0, 20,   38,   0.055f, 18.0f},
        {EXCITE_SHATTER, 1, 45,   65,   0.042f, 0.95f},
        {EXCITE_SHATTER, 2, 180,  200,  0.036f, 0.85f},
        {EXCITE_SHATTER, 3, 410,  430,  0.031f, 0.80f},
        {EXCITE_SHATTER, 0, 740,  760,  0.026f, 0.72f},
        {EXCITE_SHATTER, 2, 1180, 1200, 0.021f, 0.65f},
        {EXCITE_SHATTER, 1, 1850, 1870, 0.016f, 0.58f},
        {EXCITE_SHATTER, 3, 2600, 2620, 0.012f, 0.50f},
    };
    synthesize_events(bank, shatter_ev, 8, pcm, FRAME_LEN);
    analyze_spectrum(fft_cfg, pcm, 64, digest_buf, &d_idx);
    analyze_spectrum(fft_cfg, pcm, 1280, digest_buf, &d_idx);
    for (int i = 0; i < FRAME_LEN; i += 32) {
        digest_buf[d_idx++] = q_f64((double)pcm[i], 1e5);
    }

    digest_buf[d_idx++] = (int64_t)modal_clamped_count();

    return (uint64_t)XXH64(digest_buf, (size_t)d_idx * sizeof(int64_t), 0x4D4F44414C534E44ULL);
}
