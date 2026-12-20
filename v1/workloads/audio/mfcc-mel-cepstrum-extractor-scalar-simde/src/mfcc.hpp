#pragma once

#include <stdint.h>
#include <stddef.h>
#include "kiss_fftr.h"

namespace mfcc {

static constexpr int N_FFT = 512;
static constexpr int N_BINS = (N_FFT / 2) + 1; // 257
static constexpr int N_BINS_PAD = 260;         // padded multiple of 4 for simd128
static constexpr int HOP_LEN = 160;
static constexpr int N_MELS = 26;
static constexpr int N_MELS_PAD = 28;          // padded multiple of 4 for simd128
static constexpr int N_MFCC = 13;

struct Extractor {
    float sample_rate;
    float f_min;
    float f_max;
    float pre_emph;
    float lifter_l;

    kiss_fftr_cfg fft_cfg;

    // Aligned buffers for simd128
    alignas(16) float hamming[N_FFT];
    alignas(16) float mel_weights[N_MELS][N_BINS_PAD];
    int mel_start[N_MELS];
    int mel_end[N_MELS];

    alignas(16) float dct_mat[N_MFCC][N_MELS_PAD];
    alignas(16) float lifter[N_MFCC];

    // Scratch frame buffers
    alignas(16) float frame[N_FFT];
    alignas(16) kiss_fft_cpx spec[N_BINS_PAD];
    alignas(16) float power[N_BINS_PAD];
    alignas(16) float mel_energies[N_MELS_PAD];
};

void init_extractor(Extractor *ext, float sample_rate, float f_min, float f_max);
void extract_frame(Extractor *ext, const float *pcm, float prev_sample, float *out_mfcc);
void compute_deltas(const float *feats, int n_frames, int n_dim, int width, float *out_deltas);
void apply_cmvn(float *feats, int n_frames, int n_dim);

} // namespace mfcc
