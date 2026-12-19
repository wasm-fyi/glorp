#include "hrtf_database.hpp"

#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

#include "glorp_shim.h"
#include "kiss_fftr.h"

namespace glorp_binaural {

namespace {

static constexpr float kPi = 3.14159265358979323846f;
static constexpr float kTwoPi = 6.28318530717959647692f;
static constexpr float kElevDeg[NUM_ELEV] = {
    -30.0f, -15.0f, 0.0f, 15.0f, 30.0f, 45.0f, 60.0f
};

inline float clampf(float v, float lo, float hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

// Compute physical magnitude-squared HRTF response for one ear at a given direction.
// Combines:
//   1. Brown-Duda (1998) spherical head diffraction/shadowing model
//   2. Algazi/KEMAR pinna concha resonance + elevation-dependent spectral notches
//   3. Shoulder/torso bounce interference
static void synth_ear_magnitude(float dir_x, float dir_y, float dir_z,
                                float ear_sign,  // -1 for left ear, +1 for right ear
                                float elev_deg, float azim_rad,
                                float *mag_out) {
    // Ear outward normal is (ear_sign, 0, 0)
    const float cos_ear = clampf(dir_x * ear_sign, -1.0f, 1.0f);
    // theta_ear in [0, pi]: 0 = ipsilateral (facing ear), pi = contralateral (shadowed)
    const float sin_ear = sqrtf(clampf(1.0f - cos_ear * cos_ear, 0.0f, 1.0f));
    const float theta_ear = static_cast<float>(atan2(static_cast<double>(sin_ear),
                                                     static_cast<double>(cos_ear)));

    // Brown-Duda head shadow parameter alpha
    const float alpha_min = 0.12f;
    const float theta_min = 2.61799388f;  // 150 deg in radians
    const float clamped_theta = theta_ear < theta_min ? theta_ear : theta_min;
    const float alpha = 1.0f + 0.5f * alpha_min +
                        (1.0f - 0.5f * alpha_min) *
                            cosf(clamped_theta * (kPi / theta_min));

    const float w0 = SPEED_OF_SOUND / HEAD_RADIUS_M;  // ~3920 rad/s

    // Elevation-dependent KEMAR pinna notch frequencies
    const float front_bias = 0.5f * (1.0f + dir_y);  // 1 in front, 0 in back
    const float f_concha = 4150.0f + 180.0f * cos_ear;
    const float f_notch1 = 6800.0f + 42.0f * elev_deg + 250.0f * front_bias;
    const float f_notch2 = 10900.0f + 28.0f * elev_deg - 650.0f * cosf(azim_rad);
    const float notch1_depth = 0.62f + 0.18f * front_bias;
    const float notch2_depth = 0.45f + 0.20f * (1.0f - front_bias);

    // Torso reflection delay & gain (stronger when source is elevated above shoulder)
    const float elev_rad = elev_deg * (kPi / 180.0f);
    const float torso_delay = 0.00072f * (1.0f + 0.45f * sinf(elev_rad));
    const float torso_gain = 0.18f * (0.7f + 0.3f * cos_ear) * (1.0f - 0.35f * sinf(elev_rad));

    for (int k = 0; k < HRTF_NUM_BINS; ++k) {
        const float freq = static_cast<float>(k) * (static_cast<float>(SAMPLE_RATE) /
                                                    static_cast<float>(HRTF_FFT_SIZE));
        const float w = kTwoPi * freq;
        const float wn = w / w0;

        // 1. Spherical head diffraction magnitude: |(1 + j*wn*alpha) / (1 + j*wn)|
        const float num_sq = 1.0f + (wn * alpha) * (wn * alpha);
        const float den_sq = 1.0f + wn * wn;
        float mag = sqrtf(num_sq / den_sq);

        // 2. Pinna concha boost (peaking resonator)
        const float d_concha = (freq - f_concha) / 1150.0f;
        const float concha_boost = 1.0f + (0.48f + 0.15f * front_bias) /
                                              (1.0f + d_concha * d_concha);
        mag *= concha_boost;

        // 3. Elevation-dependent pinna spectral notches
        const float d_n1 = (freq - f_notch1) / 850.0f;
        const float n1 = 1.0f - notch1_depth / (1.0f + d_n1 * d_n1);
        const float d_n2 = (freq - f_notch2) / 1100.0f;
        const float n2 = 1.0f - notch2_depth / (1.0f + d_n2 * d_n2);
        mag *= (n1 * n2);

        // 4. Front-back high-frequency pinna shadowing (pinna flange shields rear)
        if (dir_y < 0.0f) {
            const float rear = -dir_y;
            const float hf = freq / 9000.0f;
            mag *= 1.0f / (1.0f + 0.35f * rear * hf * hf);
        }

        // 5. Torso bounce comb ripple (mostly low-mid frequencies < 4 kHz)
        const float torso_lpf = 1.0f / (1.0f + (freq / 2600.0f) * (freq / 2600.0f));
        const float phase = kTwoPi * freq * torso_delay;
        const float comb_re = 1.0f + torso_gain * torso_lpf * cosf(phase);
        const float comb_im = -torso_gain * torso_lpf * sinf(phase);
        mag *= sqrtf(comb_re * comb_re + comb_im * comb_im);

        // 6. Smooth anti-aliasing ear-canal roll-off near Nyquist
        const float nyq_ratio = freq / 18500.0f;
        mag *= 1.0f / sqrtf(1.0f + nyq_ratio * nyq_ratio * nyq_ratio * nyq_ratio);

        mag_out[k] = mag < 0.015f ? 0.015f : mag;
    }
}

// Reconstruct a causal minimum-phase 128-tap HRIR from target magnitude spectrum
// via real cepstrum and Hilbert transform using vendored KissFFT.
static void minimum_phase_hrir_from_mag(kiss_fftr_cfg fwd_cfg, kiss_fftr_cfg inv_cfg,
                                        const float *mag, float *out_hrir_128) {
    kiss_fft_cpx spec[HRTF_NUM_BINS];
    float cepstrum[HRTF_FFT_SIZE];
    float hrir_full[HRTF_FFT_SIZE];

    // Step 1: Log-magnitude spectrum (zero phase)
    for (int k = 0; k < HRTF_NUM_BINS; ++k) {
        spec[k].r = logf(mag[k]);
        spec[k].i = 0.0f;
    }

    // Step 2: Inverse real FFT -> real cepstrum
    kiss_fftri(inv_cfg, spec, cepstrum);
    const float inv_n = 1.0f / static_cast<float>(HRTF_FFT_SIZE);

    // Step 3: Causal minimum-phase cepstral window (Hilbert relation)
    cepstrum[0] *= inv_n;
    for (int n = 1; n < HRTF_FFT_SIZE / 2; ++n) {
        cepstrum[n] *= (2.0f * inv_n);
    }
    cepstrum[HRTF_FFT_SIZE / 2] *= inv_n;
    for (int n = HRTF_FFT_SIZE / 2 + 1; n < HRTF_FFT_SIZE; ++n) {
        cepstrum[n] = 0.0f;
    }

    // Step 4: Forward real FFT -> complex analytic log-spectrum
    kiss_fftr(fwd_cfg, cepstrum, spec);

    // Step 5: Complex exponential -> minimum-phase HRTF transfer function
    for (int k = 0; k < HRTF_NUM_BINS; ++k) {
        const float g = expf(clampf(spec[k].r, -8.0f, 4.0f));
        const float ph = spec[k].i;
        spec[k].r = g * cosf(ph);
        spec[k].i = g * sinf(ph);
    }

    // Step 6: Inverse real FFT -> causal minimum-phase HRIR
    kiss_fftri(inv_cfg, spec, hrir_full);

    // Truncate to 128 taps with smooth 16-tap half-Hann fade-out tail
    for (int n = 0; n < HRIR_TAPS; ++n) {
        float w = 1.0f;
        if (n >= HRIR_TAPS - 16) {
            const float t = static_cast<float>(n - (HRIR_TAPS - 16)) / 16.0f;
            w = 0.5f * (1.0f + cosf(kPi * t));
        }
        out_hrir_128[n] = hrir_full[n] * inv_n * w;
    }
}

}  // namespace

KemarHrtfDatabase::KemarHrtfDatabase() : table_(nullptr), digest_(0) {}

KemarHrtfDatabase::~KemarHrtfDatabase() {
    if (table_) {
        glorp_free(table_);
        table_ = nullptr;
    }
}

void KemarHrtfDatabase::compute_woodworth_itd(float lateral_rad, float elevation_rad,
                                              float &itd_left_samp, float &itd_right_samp) {
    const float abs_lat = fabsf(lateral_rad);
    const float clamped = abs_lat > (0.5f * kPi) ? (0.5f * kPi) : abs_lat;
    // Woodworth-Schlosberg spherical-head ITD formula: (a / c) * (theta + sin(theta))
    // Slight elevation attenuation accounts for effective horizontal radius at high elevations
    const float elev_scale = 0.85f + 0.15f * cosf(elevation_rad);
    const float itd_sec = (HEAD_RADIUS_M / SPEED_OF_SOUND) *
                          (clamped + sinf(clamped)) * elev_scale;
    const float itd_samp = itd_sec * static_cast<float>(SAMPLE_RATE);

    if (lateral_rad >= 0.0f) {
        // Source is to the right (+x): right ear leads, left ear delayed
        itd_right_samp = 0.0f;
        itd_left_samp = itd_samp;
    } else {
        // Source is to the left (-x): left ear leads, right ear delayed
        itd_left_samp = 0.0f;
        itd_right_samp = itd_samp;
    }
}

bool KemarHrtfDatabase::build() {
    const size_t total = static_cast<size_t>(NUM_ELEV * NUM_AZIM);
    table_ = static_cast<HrirPair *>(glorp_calloc(total, sizeof(HrirPair)));
    if (!table_) return false;

    kiss_fftr_cfg fwd_cfg = kiss_fftr_alloc(HRTF_FFT_SIZE, 0, nullptr, nullptr);
    kiss_fftr_cfg inv_cfg = kiss_fftr_alloc(HRTF_FFT_SIZE, 1, nullptr, nullptr);
    if (!fwd_cfg || !inv_cfg) return false;

    float mag_l[HRTF_NUM_BINS];
    float mag_r[HRTF_NUM_BINS];

    uint64_t h = glorp_fnv1a64_init();

    for (int ei = 0; ei < NUM_ELEV; ++ei) {
        const float elev_deg = kElevDeg[ei];
        const float elev_rad = elev_deg * (kPi / 180.0f);
        const float cos_el = cosf(elev_rad);
        const float sin_el = sinf(elev_rad);

        for (int ai = 0; ai < NUM_AZIM; ++ai) {
            const float az_deg = static_cast<float>(ai) * (360.0f / static_cast<float>(NUM_AZIM));
            const float az_rad = az_deg * (kPi / 180.0f);

            // Audio head-local unit vector: +x right, +y forward, +z up
            const float dir_x = cos_el * sinf(az_rad);
            const float dir_y = cos_el * cosf(az_rad);
            const float dir_z = sin_el;

            HrirPair &pair = table_[ei * NUM_AZIM + ai];
            synth_ear_magnitude(dir_x, dir_y, dir_z, -1.0f, elev_deg, az_rad, mag_l);
            synth_ear_magnitude(dir_x, dir_y, dir_z, +1.0f, elev_deg, az_rad, mag_r);

            minimum_phase_hrir_from_mag(fwd_cfg, inv_cfg, mag_l, pair.left);
            minimum_phase_hrir_from_mag(fwd_cfg, inv_cfg, mag_r, pair.right);

            const float lat_rad = static_cast<float>(
                atan2(static_cast<double>(dir_x),
                      static_cast<double>(sqrtf(dir_y * dir_y + dir_z * dir_z))));
            compute_woodworth_itd(lat_rad, elev_rad,
                                  pair.itd_left_samples, pair.itd_right_samples);

            // Mix sparse diagnostic digest of generated HRIR database
            const int32_t q_l0 = __builtin_wasm_trunc_saturate_s_i32_f32(pair.left[0] * 32768.0f);
            const int32_t q_r0 = __builtin_wasm_trunc_saturate_s_i32_f32(pair.right[0] * 32768.0f);
            const int32_t q_l8 = __builtin_wasm_trunc_saturate_s_i32_f32(pair.left[8] * 32768.0f);
            const int32_t q_r8 = __builtin_wasm_trunc_saturate_s_i32_f32(pair.right[8] * 32768.0f);
            h = glorp_fnv1a64_u64(h, (static_cast<uint64_t>(static_cast<uint32_t>(q_l0)) << 32) |
                                     static_cast<uint32_t>(q_r0));
            h = glorp_fnv1a64_u64(h, (static_cast<uint64_t>(static_cast<uint32_t>(q_l8)) << 32) |
                                     static_cast<uint32_t>(q_r8));
        }
    }

    kiss_fftr_free(fwd_cfg);
    kiss_fftr_free(inv_cfg);

    digest_ = h;
    return true;
}

void KemarHrtfDatabase::interpolate_hrir(float azimuth_rad, float elevation_rad,
                                         float *out_left_128, float *out_right_128,
                                         float &out_itd_left, float &out_itd_right) const {
    // Wrap azimuth into [0, 2*pi)
    float az = azimuth_rad;
    while (az < 0.0f) az += kTwoPi;
    while (az >= kTwoPi) az -= kTwoPi;

    const float az_pos = az * (static_cast<float>(NUM_AZIM) / kTwoPi);
    int az0 = static_cast<int>(floorf(az_pos));
    if (az0 < 0) az0 = 0;
    if (az0 >= NUM_AZIM) az0 -= NUM_AZIM;
    const int az1 = (az0 + 1) % NUM_AZIM;
    const float az_frac = clampf(az_pos - static_cast<float>(az0), 0.0f, 1.0f);

    // Elevation index in [-30, +60] deg with 15 deg stride
    const float el_deg = clampf(elevation_rad * (180.0f / kPi), -30.0f, 60.0f);
    const float el_pos = (el_deg + 30.0f) * (1.0f / 15.0f);
    int el0 = static_cast<int>(floorf(el_pos));
    if (el0 < 0) el0 = 0;
    if (el0 >= NUM_ELEV - 1) el0 = NUM_ELEV - 2;
    const int el1 = el0 + 1;
    const float el_frac = clampf(el_pos - static_cast<float>(el0), 0.0f, 1.0f);

    const float w00 = (1.0f - el_frac) * (1.0f - az_frac);
    const float w01 = (1.0f - el_frac) * az_frac;
    const float w10 = el_frac * (1.0f - az_frac);
    const float w11 = el_frac * az_frac;

    const HrirPair &p00 = table_[el0 * NUM_AZIM + az0];
    const HrirPair &p01 = table_[el0 * NUM_AZIM + az1];
    const HrirPair &p10 = table_[el1 * NUM_AZIM + az0];
    const HrirPair &p11 = table_[el1 * NUM_AZIM + az1];

    const v128_t vw00 = wasm_f32x4_splat(w00);
    const v128_t vw01 = wasm_f32x4_splat(w01);
    const v128_t vw10 = wasm_f32x4_splat(w10);
    const v128_t vw11 = wasm_f32x4_splat(w11);

    for (int i = 0; i < HRIR_TAPS; i += 4) {
        v128_t l_acc = wasm_f32x4_mul(wasm_v128_load(&p00.left[i]), vw00);
        l_acc = wasm_f32x4_add(l_acc, wasm_f32x4_mul(wasm_v128_load(&p01.left[i]), vw01));
        l_acc = wasm_f32x4_add(l_acc, wasm_f32x4_mul(wasm_v128_load(&p10.left[i]), vw10));
        l_acc = wasm_f32x4_add(l_acc, wasm_f32x4_mul(wasm_v128_load(&p11.left[i]), vw11));
        wasm_v128_store(&out_left_128[i], l_acc);

        v128_t r_acc = wasm_f32x4_mul(wasm_v128_load(&p00.right[i]), vw00);
        r_acc = wasm_f32x4_add(r_acc, wasm_f32x4_mul(wasm_v128_load(&p01.right[i]), vw01));
        r_acc = wasm_f32x4_add(r_acc, wasm_f32x4_mul(wasm_v128_load(&p10.right[i]), vw10));
        r_acc = wasm_f32x4_add(r_acc, wasm_f32x4_mul(wasm_v128_load(&p11.right[i]), vw11));
        wasm_v128_store(&out_right_128[i], r_acc);
    }

    // Smooth analytic ITD directly from continuous spherical coordinates
    const float cos_el = cosf(elevation_rad);
    const float dir_x = cos_el * sinf(azimuth_rad);
    const float dir_y = cos_el * cosf(azimuth_rad);
    const float dir_z = sinf(elevation_rad);
    const float lat_rad = static_cast<float>(
        atan2(static_cast<double>(dir_x),
              static_cast<double>(sqrtf(dir_y * dir_y + dir_z * dir_z))));
    compute_woodworth_itd(lat_rad, elevation_rad, out_itd_left, out_itd_right);
}

}  // namespace glorp_binaural
