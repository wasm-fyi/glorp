#include "mfcc.hpp"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

namespace mfcc {

static inline float hz_to_mel(float hz) {
    return 2595.0f * (logf(1.0f + hz / 700.0f) / logf(10.0f));
}

static inline float mel_to_hz(float mel) {
    return 700.0f * (powf(10.0f, mel / 2595.0f) - 1.0f);
}

static inline float hsum_f32x4(v128_t v) {
    v128_t shuf = wasm_i32x4_shuffle(v, v, 2, 3, 0, 1);
    v128_t sum1 = wasm_f32x4_add(v, shuf);
    v128_t shuf2 = wasm_i32x4_shuffle(sum1, sum1, 1, 0, 3, 2);
    v128_t sum2 = wasm_f32x4_add(sum1, shuf2);
    return wasm_f32x4_extract_lane(sum2, 0);
}

void init_extractor(Extractor *ext, float sample_rate, float f_min, float f_max) {
    memset(ext, 0, sizeof(Extractor));
    ext->sample_rate = sample_rate;
    ext->f_min = f_min;
    ext->f_max = f_max;
    ext->pre_emph = 0.97f;
    ext->lifter_l = 22.0f;

    ext->fft_cfg = kiss_fftr_alloc(N_FFT, 0, nullptr, nullptr);

    // Hamming window
    for (int n = 0; n < N_FFT; ++n) {
        ext->hamming[n] = 0.54f - 0.46f * cosf((2.0f * (float)M_PI * (float)n) / (float)(N_FFT - 1));
    }

    // Triangular Mel filterbank (HTK Mel scale, Slaney area normalization)
    float mel_lo = hz_to_mel(f_min);
    float mel_hi = hz_to_mel(f_max);
    float mel_pts[N_MELS + 2];
    int bin_pts[N_MELS + 2];
    for (int m = 0; m < N_MELS + 2; ++m) {
        mel_pts[m] = mel_lo + (mel_hi - mel_lo) * (float)m / (float)(N_MELS + 1);
        float hz = mel_to_hz(mel_pts[m]);
        int b = (int)floorf(((float)(N_FFT + 1) * hz) / sample_rate);
        if (b < 0) b = 0;
        if (b > N_BINS - 1) b = N_BINS - 1;
        bin_pts[m] = b;
    }

    for (int m = 0; m < N_MELS; ++m) {
        int left = bin_pts[m];
        int center = bin_pts[m + 1];
        int right = bin_pts[m + 2];
        if (center <= left) center = left + 1;
        if (right <= center) right = center + 1;
        if (right > N_BINS - 1) right = N_BINS - 1;

        ext->mel_start[m] = left & ~3; // align down to 4 for simd128
        ext->mel_end[m] = (right + 4) & ~3;

        float hz_left = mel_to_hz(mel_pts[m]);
        float hz_right = mel_to_hz(mel_pts[m + 2]);
        float enorm = 2.0f / (hz_right - hz_left + 1e-6f);

        for (int k = left; k < center && k < N_BINS; ++k) {
            ext->mel_weights[m][k] = ((float)(k - left) / (float)(center - left)) * enorm;
        }
        for (int k = center; k <= right && k < N_BINS; ++k) {
            ext->mel_weights[m][k] = ((float)(right - k) / (float)(right - center)) * enorm;
        }
    }

    // Orthonormal DCT-II matrix + sinusoidal cepstral lifter
    float scale0 = sqrtf(1.0f / (float)N_MELS);
    float scalek = sqrtf(2.0f / (float)N_MELS);
    for (int c = 0; c < N_MFCC; ++c) {
        float sc = (c == 0) ? scale0 : scalek;
        for (int m = 0; m < N_MELS; ++m) {
            ext->dct_mat[c][m] = sc * cosf((float)M_PI * (float)c * ((float)m + 0.5f) / (float)N_MELS);
        }
        ext->lifter[c] = (c == 0)
            ? 1.0f
            : (1.0f + (ext->lifter_l * 0.5f) * sinf((float)M_PI * (float)c / ext->lifter_l));
    }
}

void extract_frame(Extractor *ext, const float *pcm, float prev_sample, float *out_mfcc) {
    // 1. Pre-emphasis + Hamming window using simd128
    const float alpha = ext->pre_emph;
    ext->frame[0] = (pcm[0] - alpha * prev_sample) * ext->hamming[0];
    v128_t valpha = wasm_f32x4_splat(alpha);
    for (int n = 1; n + 4 <= N_FFT; n += 4) {
        // Unaligned loads for pcm[n] and pcm[n-1]
        v128_t cur = wasm_v128_load(&pcm[n]);
        v128_t prv = wasm_v128_load(&pcm[n - 1]);
        v128_t win = wasm_v128_load(&ext->hamming[n]);
        v128_t pre = wasm_f32x4_sub(cur, wasm_f32x4_mul(valpha, prv));
        wasm_v128_store(&ext->frame[n], wasm_f32x4_mul(pre, win));
    }
    for (int n = N_FFT - ((N_FFT - 1) & 3); n < N_FFT; ++n) {
        ext->frame[n] = (pcm[n] - alpha * pcm[n - 1]) * ext->hamming[n];
    }

    // 2. Real-to-complex FFT via vendored kissfft
    kiss_fftr(ext->fft_cfg, ext->frame, ext->spec);

    // 3. Periodogram power spectrum |X[k]|^2 / N_FFT via simd128
    const float inv_n = 1.0f / (float)N_FFT;
    const v128_t vinv = wasm_f32x4_splat(inv_n);
    const float *sp = reinterpret_cast<const float *>(ext->spec);
    for (int k = 0; k < N_BINS; k += 4) {
        // Two complex pairs per v128 load: [r0, i0, r1, i1] and [r2, i2, r3, i3]
        v128_t c01 = wasm_v128_load(&sp[2 * k]);
        v128_t c23 = wasm_v128_load(&sp[2 * k + 4]);
        v128_t sq01 = wasm_f32x4_mul(c01, c01);
        v128_t sq23 = wasm_f32x4_mul(c23, c23);
        // Pairwise add real^2 + imag^2
        v128_t r01 = wasm_i32x4_shuffle(sq01, sq23, 0, 2, 4, 6);
        v128_t i01 = wasm_i32x4_shuffle(sq01, sq23, 1, 3, 5, 7);
        v128_t pwr = wasm_f32x4_mul(wasm_f32x4_add(r01, i01), vinv);
        wasm_v128_store(&ext->power[k], pwr);
    }
    for (int k = N_BINS; k < N_BINS_PAD; ++k) {
        ext->power[k] = 0.0f;
    }

    // 4. Triangular Mel filterbank matrix multiply + log compression
    for (int m = 0; m < N_MELS; ++m) {
        v128_t acc = wasm_f32x4_splat(0.0f);
        int s = ext->mel_start[m];
        int e = ext->mel_end[m];
        for (int k = s; k < e; k += 4) {
            v128_t p = wasm_v128_load(&ext->power[k]);
            v128_t w = wasm_v128_load(&ext->mel_weights[m][k]);
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(p, w));
        }
        float energy = hsum_f32x4(acc);
        if (energy < 1e-10f) energy = 1e-10f;
        ext->mel_energies[m] = logf(energy);
    }

    // 5. DCT-II + cepstral liftering via simd128
    for (int c = 0; c < N_MFCC; ++c) {
        v128_t acc = wasm_f32x4_splat(0.0f);
        for (int m = 0; m < N_MELS_PAD; m += 4) {
            v128_t e = wasm_v128_load(&ext->mel_energies[m]);
            v128_t d = wasm_v128_load(&ext->dct_mat[c][m]);
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(e, d));
        }
        out_mfcc[c] = hsum_f32x4(acc) * ext->lifter[c];
    }
}

void compute_deltas(const float *feats, int n_frames, int n_dim, int width, float *out_deltas) {
    float denom = 0.0f;
    for (int n = 1; n <= width; ++n) denom += 2.0f * (float)(n * n);

    for (int t = 0; t < n_frames; ++t) {
        for (int d = 0; d < n_dim; ++d) {
            float num = 0.0f;
            for (int n = 1; n <= width; ++n) {
                int t_pos = (t + n < n_frames) ? (t + n) : (n_frames - 1);
                int t_neg = (t - n >= 0) ? (t - n) : 0;
                num += (float)n * (feats[t_pos * n_dim + d] - feats[t_neg * n_dim + d]);
            }
            out_deltas[t * n_dim + d] = num / denom;
        }
    }
}

void apply_cmvn(float *feats, int n_frames, int n_dim) {
    for (int d = 0; d < n_dim; ++d) {
        float mean = 0.0f;
        for (int t = 0; t < n_frames; ++t) mean += feats[t * n_dim + d];
        mean /= (float)n_frames;

        float var = 0.0f;
        for (int t = 0; t < n_frames; ++t) {
            float diff = feats[t * n_dim + d] - mean;
            feats[t * n_dim + d] = diff;
            var += diff * diff;
        }
        float inv_std = 1.0f / sqrtf(var / (float)n_frames + 1e-6f);
        for (int t = 0; t < n_frames; ++t) {
            feats[t * n_dim + d] *= inv_std;
        }
    }
}

} // namespace mfcc
