#ifndef GLORP_PHASE_CORR_HPP
#define GLORP_PHASE_CORR_HPP

#include <stdint.h>
#include <stddef.h>
#include "kiss_fft.h"

constexpr int PC_N = 64;
constexpr int PC_PIX = PC_N * PC_N;

struct PhaseShiftResult {
    float dx;
    float dy;
    float peak;
    float psr;
};

struct SimilarityTransform {
    float scale;
    float angle_rad;
    float dx;
    float dy;
    float psr_rot;
    float psr_trans;
};

void apply_hanning_2d(const float *src, kiss_fft_cpx *dst, int w, int h);
void compute_fft2d(kiss_fft_cfg cfg_x, kiss_fft_cfg cfg_y, const kiss_fft_cpx *in, kiss_fft_cpx *out, int w, int h);
void normalized_cross_power_simd(const kiss_fft_cpx *f1, const kiss_fft_cpx *f2, kiss_fft_cpx *r_out, size_t n);
PhaseShiftResult phase_correlate_2d(kiss_fft_cfg fwd, kiss_fft_cfg inv, const float *img1, const float *img2, int w, int h);

void highpass_log_magnitude(const kiss_fft_cpx *spec, float *mag_hp, int w, int h);
void resample_log_polar(const float *mag, float *lp_out, int w, int h);
void warp_similarity(const float *src, float *dst, int w, int h, float inv_scale, float angle_rad);
SimilarityTransform register_fourier_mellin(kiss_fft_cfg fwd, kiss_fft_cfg inv, const float *img_ref, const float *img_mov, int w, int h);

#endif
