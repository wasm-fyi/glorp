#include "tactile.hpp"
#include "glorp_shim.h"
#include <math.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }

namespace tactile {

void BiquadHpf::init(float fc_hz, float fs_hz) {
    const float omega = 2.0f * static_cast<float>(M_PI) * (fc_hz / fs_hz);
    const float sn = sinf(omega);
    const float cs = cosf(omega);
    const float q = 0.70710678f; // Butterworth Q
    const float alpha = sn / (2.0f * q);
    const float a0 = 1.0f + alpha;
    const float inv_a0 = 1.0f / a0;

    b0 = ((1.0f + cs) * 0.5f) * inv_a0;
    b1 = -(1.0f + cs) * inv_a0;
    b2 = ((1.0f + cs) * 0.5f) * inv_a0;
    a1 = (-2.0f * cs) * inv_a0;
    a2 = (1.0f - alpha) * inv_a0;
    reset();
}

void BiquadHpf::reset() {
    z1 = 0.0f;
    z2 = 0.0f;
}

void BiquadHpf::seed_dc(float x) {
    z1 = -b0 * x;
    z2 = b2 * x;
}

float BiquadHpf::process(float x) {
    const float y = b0 * x + z1;
    z1 = b1 * x - a1 * y + z2;
    z2 = b2 * x - a2 * y;
    return y;
}

void SlipShearClassifier::init(float mu_crit) {
    mu_crit_ = mu_crit;
    ring_idx_ = 0;
    sample_count_ = 0;
    prev_cop_x_ = 0.0f;
    prev_cop_y_ = 0.0f;
    has_prev_cop_ = false;
    last_fz_ = 0.0f;
    last_fx_ = 0.0f;
    last_fy_ = 0.0f;
    smoothed_score_ = 0.0f;
    last_peak_bin_ = 0;
    last_out_ = {SlipClass::Stable, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f};

    for (int t = 0; t < NUM_TAXELS; t++) {
        hpf_[t].init(45.0f, SAMPLE_RATE_HZ);
        for (int n = 0; n < FFT_N; n++) {
            ring_[t][n] = 0.0f;
        }
    }
    for (int n = 0; n < FFT_N; n++) {
        hann_[n] = 0.5f * (1.0f - cosf((2.0f * static_cast<float>(M_PI) * static_cast<float>(n)) / static_cast<float>(FFT_N - 1)));
    }

    fft_cfg_ = kiss_fftr_alloc(FFT_N, 0, nullptr, nullptr);
}

void SlipShearClassifier::destroy() {
    if (fft_cfg_) {
        kiss_fftr_free(fft_cfg_);
        fft_cfg_ = nullptr;
    }
}

ClassifierOutput SlipShearClassifier::push_sample(const TactileSample& s) {
    float sum_p = 0.0f;
    float cop_x_num = 0.0f;
    float cop_y_num = 0.0f;

    for (int t = 0; t < NUM_TAXELS; t++) {
        const float p = s.pressure[t] > 0.0f ? s.pressure[t] : 0.0f;
        if (sample_count_ == 0U) {
            hpf_[t].seed_dc(p);
        }
        const float hp = hpf_[t].process(p);
        ring_[t][ring_idx_] = hp;

        const float tx = static_cast<float>(t % GRID_DIM) - 1.5f;
        const float ty = static_cast<float>(t / GRID_DIM) - 1.5f;
        sum_p += p;
        cop_x_num += tx * p;
        cop_y_num += ty * p;
    }

    ring_idx_ = (ring_idx_ + 1U) % static_cast<uint32_t>(FFT_N);
    sample_count_ += 1U;

    last_fz_ = sum_p;
    last_fx_ = s.shear_x;
    last_fy_ = s.shear_y;

    if (sum_p > 0.1f) {
        const float cx = cop_x_num / sum_p;
        const float cy = cop_y_num / sum_p;
        if (has_prev_cop_) {
            const float dx = cx - prev_cop_x_;
            const float dy = cy - prev_cop_y_;
            last_out_.cop_velocity = sqrtf(dx * dx + dy * dy) * SAMPLE_RATE_HZ;
        }
        prev_cop_x_ = cx;
        prev_cop_y_ = cy;
        has_prev_cop_ = true;
    }

    if (sample_count_ >= static_cast<uint32_t>(FFT_N) && (sample_count_ % static_cast<uint32_t>(HOP_SAMPLES)) == 0U) {
        ClassifierOutput frame_out{};
        if (evaluate_frame(frame_out)) {
            last_out_ = frame_out;
        }
    }
    return last_out_;
}

bool SlipShearClassifier::evaluate_frame(ClassifierOutput& out) {
    if (!fft_cfg_) return false;

    float bin_power_sum[FFT_BINS];
    for (int k = 0; k < FFT_BINS; k++) {
        bin_power_sum[k] = 0.0f;
    }

    const float bin_hz = SAMPLE_RATE_HZ / static_cast<float>(FFT_N); // 15.625 Hz/bin

    // Run 64-pt real FFT (kiss_fftr) across all 16 high-passed tactile channels
    for (int t = 0; t < NUM_TAXELS; t++) {
        for (int n = 0; n < FFT_N; n++) {
            const uint32_t idx = (ring_idx_ + static_cast<uint32_t>(n)) % static_cast<uint32_t>(FFT_N);
            fft_in_[n] = ring_[t][idx] * hann_[n];
        }
        kiss_fftr(fft_cfg_, fft_in_, fft_out_);

        for (int k = 1; k < FFT_BINS; k++) {
            const float re = fft_out_[k].r;
            const float im = fft_out_[k].i;
            bin_power_sum[k] += (re * re + im * im);
        }
    }

    float total_energy = 0.0f;
    float hf_energy = 0.0f; // 125 Hz .. 437.5 Hz (bins 8..28) stick-slip band
    float weighted_freq = 0.0f;
    float max_bin_p = -1.0f;
    int peak_bin = 0;

    for (int k = 1; k < FFT_BINS; k++) {
        const float p = bin_power_sum[k];
        total_energy += p;
        weighted_freq += (static_cast<float>(k) * bin_hz) * p;
        if (k >= 8 && k <= 28) {
            hf_energy += p;
        }
        if (p > max_bin_p) {
            max_bin_p = p;
            peak_bin = k;
        }
    }
    last_peak_bin_ = peak_bin;

    const float hf_ratio = (total_energy > 1e-6f) ? (hf_energy / total_energy) : 0.0f;
    const float centroid_hz = (total_energy > 1e-6f) ? (weighted_freq / total_energy) : 0.0f;

    const float shear_mag = sqrtf(last_fx_ * last_fx_ + last_fy_ * last_fy_);
    const float fz_safe = (last_fz_ > 0.25f) ? last_fz_ : 0.25f;
    const float mu_est = shear_mag / fz_safe;
    const float shear_norm = mu_est / (mu_crit_ > 0.05f ? mu_crit_ : 0.05f);

    // Scale spectral energy smoothly above baseline sensor noise floor (~0.5 N^2*samples across 16 taxels)
    const float vib_mag = (total_energy > 0.5f) ? ((total_energy - 0.5f) / 12.0f > 1.0f ? 1.0f : (total_energy - 0.5f) / 12.0f) : 0.0f;
    const float vib_active = vib_mag * hf_ratio;
    const float raw_score = 0.48f * (shear_norm > 1.5f ? 1.5f : shear_norm)
                          + 0.37f * vib_active
                          + 0.15f * (last_out_.cop_velocity / 8.0f > 1.0f ? 1.0f : last_out_.cop_velocity / 8.0f);

    smoothed_score_ = 0.65f * smoothed_score_ + 0.35f * raw_score;

    SlipClass label = SlipClass::Stable;
    if (smoothed_score_ >= 0.72f || (shear_norm >= 1.08f && vib_mag > 0.25f)) {
        label = SlipClass::GrossSlip;
    } else if (smoothed_score_ >= 0.44f || (shear_norm >= 0.80f && vib_active >= 0.35f)) {
        label = SlipClass::IncipientSlip;
    }

    out.label = label;
    out.slip_score = smoothed_score_;
    out.hf_energy_ratio = hf_ratio;
    out.spectral_centroid_hz = centroid_hz;
    out.shear_ratio = mu_est;
    out.normal_force = last_fz_;
    out.cop_velocity = last_out_.cop_velocity;
    return true;
}

} // namespace tactile
