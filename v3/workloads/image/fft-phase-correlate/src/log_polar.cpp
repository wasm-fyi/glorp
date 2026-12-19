#include "phase_corr.hpp"
#include <math.h>
#include <stdlib.h>

void highpass_log_magnitude(const kiss_fft_cpx *spec, float *mag_hp, int w, int h) {
    int hw = w / 2;
    int hh = h / 2;

    for (int y = 0; y < h; y++) {
        int sy = (y + hh) % h;
        float ny = (float)(y - hh) / (float)hh;
        float cy = cosf(0.5f * (float)M_PI * ny);
        for (int x = 0; x < w; x++) {
            int sx = (x + hw) % w;
            float nx = (float)(x - hw) / (float)hw;
            float cx = cosf(0.5f * (float)M_PI * nx);

            float X = cx * cy;
            float H = (1.0f - X) * (2.0f - X);

            const kiss_fft_cpx &c = spec[(size_t)sy * (size_t)w + (size_t)sx];
            float m = sqrtf(c.r * c.r + c.i * c.i);
            mag_hp[(size_t)y * (size_t)w + (size_t)x] = H * logf(1.0f + m);
        }
    }
}

static inline float sample_bilinear(const float *buf, int w, int h, float x, float y) {
    if (x < 0.0f || y < 0.0f || x >= (float)(w - 1) || y >= (float)(h - 1)) return 0.0f;
    int x0 = (int)x;
    int y0 = (int)y;
    float fx = x - (float)x0;
    float fy = y - (float)y0;
    float v00 = buf[(size_t)y0 * (size_t)w + (size_t)x0];
    float v10 = buf[(size_t)y0 * (size_t)w + (size_t)(x0 + 1)];
    float v01 = buf[(size_t)(y0 + 1) * (size_t)w + (size_t)x0];
    float v11 = buf[(size_t)(y0 + 1) * (size_t)w + (size_t)(x0 + 1)];
    return (v00 + fx * (v10 - v00)) * (1.0f - fy) + (v01 + fx * (v11 - v01)) * fy;
}

void resample_log_polar(const float *mag, float *lp_out, int w, int h) {
    float cx = (float)(w / 2);
    float cy = (float)(h / 2);
    float r_max = 0.48f * (float)((w < h) ? w : h);
    float log_base = logf(r_max) / (float)w;

    for (int y = 0; y < h; y++) {
        /* Map theta across [0, pi) due to conjugate symmetry of real-image FFT magnitude */
        float theta = (float)M_PI * (float)y / (float)h;
        float ct = cosf(theta);
        float st = sinf(theta);
        for (int x = 0; x < w; x++) {
            float r = expf((float)x * log_base);
            float sx = cx + r * ct;
            float sy = cy + r * st;
            lp_out[(size_t)y * (size_t)w + (size_t)x] = sample_bilinear(mag, w, h, sx, sy);
        }
    }
}

void warp_similarity(const float *src, float *dst, int w, int h, float inv_scale, float angle_rad) {
    float cx = (float)w * 0.5f;
    float cy = (float)h * 0.5f;
    float ct = cosf(angle_rad) * inv_scale;
    float st = sinf(angle_rad) * inv_scale;

    for (int y = 0; y < h; y++) {
        float dy = (float)y - cy;
        for (int x = 0; x < w; x++) {
            float dx = (float)x - cx;
            float sx = cx + ct * dx + st * dy;
            float sy = cy - st * dx + ct * dy;
            dst[(size_t)y * (size_t)w + (size_t)x] = sample_bilinear(src, w, h, sx, sy);
        }
    }
}

SimilarityTransform register_fourier_mellin(kiss_fft_cfg fwd, kiss_fft_cfg inv, const float *img_ref, const float *img_mov, int w, int h) {
    size_t n = (size_t)w * (size_t)h;
    kiss_fft_cpx *in1 = (kiss_fft_cpx *)malloc(n * sizeof(kiss_fft_cpx));
    kiss_fft_cpx *in2 = (kiss_fft_cpx *)malloc(n * sizeof(kiss_fft_cpx));
    kiss_fft_cpx *f1  = (kiss_fft_cpx *)malloc(n * sizeof(kiss_fft_cpx));
    kiss_fft_cpx *f2  = (kiss_fft_cpx *)malloc(n * sizeof(kiss_fft_cpx));

    float *mag1 = (float *)malloc(n * sizeof(float));
    float *mag2 = (float *)malloc(n * sizeof(float));
    float *lp1  = (float *)malloc(n * sizeof(float));
    float *lp2  = (float *)malloc(n * sizeof(float));
    float *warped = (float *)malloc(n * sizeof(float));

    apply_hanning_2d(img_ref, in1, w, h);
    apply_hanning_2d(img_mov, in2, w, h);
    compute_fft2d(fwd, fwd, in1, f1, w, h);
    compute_fft2d(fwd, fwd, in2, f2, w, h);

    highpass_log_magnitude(f1, mag1, w, h);
    highpass_log_magnitude(f2, mag2, w, h);
    resample_log_polar(mag1, lp1, w, h);
    resample_log_polar(mag2, lp2, w, h);

    PhaseShiftResult lp_shift = phase_correlate_2d(fwd, inv, lp1, lp2, w, h);

    float r_max = 0.48f * (float)((w < h) ? w : h);
    float log_base = logf(r_max) / (float)w;
    float est_scale = expf(-lp_shift.dx * log_base);
    float est_angle = -lp_shift.dy * (float)M_PI / (float)h;

    /* Test angle and angle + pi ambiguity (inherent to [0, pi) magnitude spectrum) */
    warp_similarity(img_mov, warped, w, h, 1.0f / est_scale, -est_angle);
    PhaseShiftResult t0 = phase_correlate_2d(fwd, inv, img_ref, warped, w, h);

    warp_similarity(img_mov, warped, w, h, 1.0f / est_scale, -(est_angle + (float)M_PI));
    PhaseShiftResult t1 = phase_correlate_2d(fwd, inv, img_ref, warped, w, h);

    PhaseShiftResult best_t = t0;
    float best_angle = est_angle;
    if (t1.psr > t0.psr) {
        best_t = t1;
        best_angle = est_angle + (float)M_PI;
    }

    free(in1); free(in2); free(f1); free(f2);
    free(mag1); free(mag2); free(lp1); free(lp2); free(warped);

    return { est_scale, best_angle, best_t.dx, best_t.dy, lp_shift.psr, best_t.psr };
}
