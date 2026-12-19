#include "ring_mod.hpp"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>
#include "xxhash.h"

extern "C" int32_t ringmod_v3_process_buf(
    const float *sig_ptr,
    const float *car_ptr,
    float *out_ptr,
    int32_t count,
    int32_t mode,
    float drive
);

void RingModulator::init() {
    const double two_pi = 2.0 * M_PI;
    for (int i = 0; i <= LUT_SIZE; i++) {
        sine_lut_[i] = static_cast<float>(sin(two_pi * static_cast<double>(i) / static_cast<double>(LUT_SIZE)));
    }

    // Windowed-sinc 15-tap half-band low-pass prototype (cutoff = 0.25 * Fs, zero-padded to 16)
    const int center = 7;
    double sum = 0.0;
    for (int k = 0; k < 15; k++) {
        int m = k - center;
        double h;
        if (m == 0) {
            h = 0.5;
        } else if ((m & 1) == 0) {
            h = 0.0;
        } else {
            double x = M_PI * 0.5 * static_cast<double>(m);
            double win = 0.54 - 0.46 * cos(two_pi * static_cast<double>(k) / 14.0);
            h = (sin(x) / x) * 0.5 * win;
        }
        hb_coeffs_[k] = static_cast<float>(h);
        sum += h;
    }
    hb_coeffs_[15] = 0.0f;
    float inv_sum = static_cast<float>(1.0 / sum);
    for (int k = 0; k < 15; k++) {
        hb_coeffs_[k] *= inv_sum;
    }

    memset(up1_hist_, 0, sizeof(up1_hist_));
    memset(up2_hist_, 0, sizeof(up2_hist_));
    memset(dn1_hist_, 0, sizeof(dn1_hist_));
    memset(dn2_hist_, 0, sizeof(dn2_hist_));
}

float RingModulator::lookup_sine(float phase01) const {
    float p = phase01 - floorf(phase01);
    float pos = p * static_cast<float>(LUT_SIZE);
    int idx = static_cast<int>(pos);
    float frac = pos - static_cast<float>(idx);
    return sine_lut_[idx] + frac * (sine_lut_[idx + 1] - sine_lut_[idx]);
}

void RingModulator::upsample_2x(const float *in, int n_in, float *hist, float *out) {
    // Zero-stuffed 2x interpolation with SIMD 16-tap half-band FIR (2x gain)
    float scratch[OS_BLOCK_SIZE + HB_TAPS];
    for (int k = 0; k < HB_TAPS - 1; k++) {
        scratch[k] = hist[k];
    }
    for (int i = 0; i < n_in; i++) {
        scratch[HB_TAPS - 1 + 2 * i] = in[i] * 2.0f;
        scratch[HB_TAPS - 1 + 2 * i + 1] = 0.0f;
    }
    const int n_out = n_in * 2;
    for (int k = 0; k < HB_TAPS - 1; k++) {
        hist[k] = scratch[n_out + k];
    }

    const v128_t c0 = wasm_v128_load(&hb_coeffs_[0]);
    const v128_t c1 = wasm_v128_load(&hb_coeffs_[4]);
    const v128_t c2 = wasm_v128_load(&hb_coeffs_[8]);
    const v128_t c3 = wasm_v128_load(&hb_coeffs_[12]);

    for (int n = 0; n < n_out; n++) {
        const float *p = &scratch[n];
        v128_t acc = wasm_f32x4_mul(wasm_v128_load(p + 0), c0);
        acc = wasm_f32x4_relaxed_madd(wasm_v128_load(p + 4), c1, acc);
        acc = wasm_f32x4_relaxed_madd(wasm_v128_load(p + 8), c2, acc);
        acc = wasm_f32x4_relaxed_madd(wasm_v128_load(p + 12), c3, acc);
        out[n] = wasm_f32x4_extract_lane(acc, 0) +
                 wasm_f32x4_extract_lane(acc, 1) +
                 wasm_f32x4_extract_lane(acc, 2) +
                 wasm_f32x4_extract_lane(acc, 3);
    }
}

void RingModulator::downsample_2x(const float *in, int n_out, float *hist, float *out) {
    const int n_in = n_out * 2;
    float scratch[OS_BLOCK_SIZE + HB_TAPS];
    for (int k = 0; k < HB_TAPS - 1; k++) {
        scratch[k] = hist[k];
    }
    for (int i = 0; i < n_in; i++) {
        scratch[HB_TAPS - 1 + i] = in[i];
    }
    for (int k = 0; k < HB_TAPS - 1; k++) {
        hist[k] = scratch[n_in + k];
    }

    const v128_t c0 = wasm_v128_load(&hb_coeffs_[0]);
    const v128_t c1 = wasm_v128_load(&hb_coeffs_[4]);
    const v128_t c2 = wasm_v128_load(&hb_coeffs_[8]);
    const v128_t c3 = wasm_v128_load(&hb_coeffs_[12]);

    for (int n = 0; n < n_out; n++) {
        const float *p = &scratch[2 * n];
        v128_t acc = wasm_f32x4_mul(wasm_v128_load(p + 0), c0);
        acc = wasm_f32x4_relaxed_madd(wasm_v128_load(p + 4), c1, acc);
        acc = wasm_f32x4_relaxed_madd(wasm_v128_load(p + 8), c2, acc);
        acc = wasm_f32x4_relaxed_madd(wasm_v128_load(p + 12), c3, acc);
        out[n] = wasm_f32x4_extract_lane(acc, 0) +
                 wasm_f32x4_extract_lane(acc, 1) +
                 wasm_f32x4_extract_lane(acc, 2) +
                 wasm_f32x4_extract_lane(acc, 3);
    }
}

void RingModulator::generate_carrier_bessel(
    int n_os, float fc_hz, float fm_hz, float beta, float &pc, float &pm, float *out_car
) {
    const float os_rate = static_cast<float>(SAMPLE_RATE * OS_FACTOR);
    const float d_pc = fc_hz / os_rate;
    const float d_pm = fm_hz / os_rate;
    const float inv_2pi = 1.0f / static_cast<float>(2.0 * M_PI);

    for (int i = 0; i < n_os; i++) {
        float mod = lookup_sine(pm);
        float ph = pc + beta * mod * inv_2pi;
        out_car[i] = lookup_sine(ph);
        pc += d_pc;
        if (pc >= 1.0f) pc -= 1.0f;
        pm += d_pm;
        if (pm >= 1.0f) pm -= 1.0f;
    }
}

RingModStats RingModulator::process_suite() {
    float in_blk[BLOCK_SIZE];
    float os2_buf[BLOCK_SIZE * 2];
    float os4_sig[OS_BLOCK_SIZE];
    float os4_car[OS_BLOCK_SIZE];
    float os4_mod[OS_BLOCK_SIZE];
    float dn2_buf[BLOCK_SIZE * 2];
    float out_blk[BLOCK_SIZE];

    uint64_t h = 14695981039346656037ULL;
    uint32_t total_faults = 0;
    double sum_sq = 0.0;
    double hf_diff_sq = 0.0;

    float sig_phase1 = 0.0f;
    float sig_phase2 = 0.0f;
    float pc = 0.0f;
    float pm = 0.0f;

    const int num_blocks = 12;
    for (int blk = 0; blk < num_blocks; blk++) {
        int mode = blk % 3; // 0: pure, 1: Bessel FM sideband, 2: diode bridge
        float drive = (blk == 5 || blk == 8) ? 2.35f : 1.0f; // Trigger try_table clip recovery

        for (int n = 0; n < BLOCK_SIZE; n++) {
            in_blk[n] = 0.65f * lookup_sine(sig_phase1) + 0.30f * lookup_sine(sig_phase2);
            sig_phase1 += 1800.0f / static_cast<float>(SAMPLE_RATE);
            sig_phase2 += 6400.0f / static_cast<float>(SAMPLE_RATE);
            if (sig_phase1 >= 1.0f) sig_phase1 -= 1.0f;
            if (sig_phase2 >= 1.0f) sig_phase2 -= 1.0f;
        }

        // 4x polyphase upsample
        upsample_2x(in_blk, BLOCK_SIZE, up1_hist_, os2_buf);
        upsample_2x(os2_buf, BLOCK_SIZE * 2, up2_hist_, os4_sig);

        // Bessel sideband carrier synthesis at 4x rate (fc = 5200 Hz, fm = 740 Hz, beta = 2.4)
        float beta = (mode == 0) ? 0.0f : 2.4f;
        generate_carrier_bessel(OS_BLOCK_SIZE, 5200.0f, 740.0f, beta, pc, pm, os4_car);

        // Wasm 3.0 typed-function-reference + exception-guarded ring modulation
        total_faults += static_cast<uint32_t>(
            ringmod_v3_process_buf(os4_sig, os4_car, os4_mod, OS_BLOCK_SIZE, mode, drive)
        );

        // 4x -> 1x polyphase anti-aliasing decimation
        downsample_2x(os4_mod, BLOCK_SIZE * 2, dn1_hist_, dn2_buf);
        downsample_2x(dn2_buf, BLOCK_SIZE, dn2_hist_, out_blk);

        h = XXH64(out_blk, sizeof(out_blk), h);
        for (int n = 0; n < BLOCK_SIZE; n++) {
            float y = out_blk[n];
            sum_sq += static_cast<double>(y * y);
            if (n > 0) {
                float d = y - out_blk[n - 1];
                hf_diff_sq += static_cast<double>(d * d);
            }
        }
    }

    RingModStats st;
    st.checksum = h;
    st.clip_faults = total_faults;
    st.rms_out = static_cast<float>(sqrt(sum_sq / static_cast<double>(num_blocks * BLOCK_SIZE)));
    st.high_band_energy = static_cast<float>(hf_diff_sq / static_cast<double>(num_blocks * BLOCK_SIZE));
    return st;
}
