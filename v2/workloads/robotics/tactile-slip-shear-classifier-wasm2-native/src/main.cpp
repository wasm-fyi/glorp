#include "tactile.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <stdint.h>

using namespace tactile;

namespace {

static constexpr uint32_t EPISODE_SAMPLES = 1024U;

static inline uint64_t quantize_f32(float x) {
    float c = x;
    if (c > 2000.0f) c = 2000.0f;
    if (c < -2000.0f) c = -2000.0f;
    return static_cast<uint64_t>(static_cast<int64_t>(c * 65536.0f));
}

static bool verify_fft_and_hpf() {
    SlipShearClassifier clf;
    clf.init(0.55f);

    // Inject static 4.0 N baseline + 250 Hz micro-vibration (bin 16 at 1000 Hz / 64 pt)
    for (uint32_t n = 0; n < 128U; n++) {
        TactileSample s{};
        const float t = static_cast<float>(n) / SAMPLE_RATE_HZ;
        const float vib = 0.35f * sinf(2.0f * static_cast<float>(M_PI) * 250.0f * t);
        for (int k = 0; k < NUM_TAXELS; k++) {
            s.pressure[k] = 1.2f + vib;
        }
        s.shear_x = 2.0f;
        s.shear_y = 0.0f;
        clf.push_sample(s);
    }

    const int peak = clf.last_peak_bin();
    clf.destroy();
    // 250 Hz / 15.625 Hz = bin 16 exactly
    return (peak == 16);
}

static TactileSample synthesize_episode_sample(uint32_t ep, uint32_t n) {
    TactileSample s{};
    const float t = static_cast<float>(n) / SAMPLE_RATE_HZ;
    const float u = static_cast<float>(n) / static_cast<float>(EPISODE_SAMPLES);

    float base_fz_per_taxel = 1.15f;
    float vib_amp = 0.004f;
    float vib_freq = 220.0f;
    float cop_shift_x = 0.0f;
    float shear_x = 2.5f;
    float shear_y = 0.5f;

    if (ep == 0U) {
        // Episode 0: Rigid stable grasp
        base_fz_per_taxel = 1.25f + 0.05f * sinf(6.0f * t);
        vib_amp = 0.003f;
        shear_x = 2.8f;
        shear_y = 0.6f;
    } else if (ep == 1U) {
        // Episode 1: Progressive tangential overload -> incipient stick-slip -> gross slip
        base_fz_per_taxel = 0.95f;
        shear_x = 3.0f + 9.0f * u;
        shear_y = 1.0f + 2.5f * u;
        if (n > 280U) {
            const float ramp = static_cast<float>(n - 280U) / 744.0f;
            vib_amp = 0.02f + 0.28f * ramp;
            vib_freq = 195.0f + 95.0f * ramp;
            cop_shift_x = 0.45f * ramp * ramp;
        }
    } else if (ep == 2U) {
        // Episode 2: Grip force relaxation / normal-force drop under constant payload
        base_fz_per_taxel = 1.10f - 0.65f * u;
        shear_x = 6.2f;
        shear_y = 1.4f;
        if (n > 360U) {
            const float ramp = static_cast<float>(n - 360U) / 664.0f;
            vib_amp = 0.04f + 0.25f * ramp;
            vib_freq = 265.0f;
            cop_shift_x = 0.35f * ramp;
        }
    } else {
        // Episode 3: Reflex grip tightening recovers from incipient slip back to stable
        if (n < 450U) {
            const float ramp = static_cast<float>(n) / 450.0f;
            base_fz_per_taxel = 0.80f;
            shear_x = 5.4f + 2.2f * ramp;
            vib_amp = 0.14f * ramp;
            vib_freq = 240.0f;
            cop_shift_x = 0.20f * ramp;
        } else {
            const float rec = static_cast<float>(n - 450U) / 574.0f;
            base_fz_per_taxel = 0.80f + 1.35f * rec; // Reflex squeeze
            shear_x = 7.6f;
            vib_amp = 0.14f * expf(-5.5f * rec);
            vib_freq = 240.0f;
            cop_shift_x = 0.20f * (1.0f - 0.5f * rec);
        }
    }

    for (int k = 0; k < NUM_TAXELS; k++) {
        const float gx = static_cast<float>(k % GRID_DIM) - 1.5f - cop_shift_x;
        const float gy = static_cast<float>(k / GRID_DIM) - 1.5f;
        // Parabolic Hertzian contact pressure dome across the fingertip pad
        const float r2 = (gx * gx + gy * gy) * 0.18f;
        const float dome = (1.0f - r2 > 0.25f) ? (1.0f - r2) : 0.25f;
        const float phase = 0.35f * static_cast<float>(k);
        const float micro_vib = vib_amp * (
            0.70f * sinf(2.0f * static_cast<float>(M_PI) * vib_freq * t + phase) +
            0.30f * cosf(2.0f * static_cast<float>(M_PI) * (vib_freq * 1.45f) * t - phase)
        );
        s.pressure[k] = base_fz_per_taxel * dome + micro_vib;
    }
    s.shear_x = shear_x;
    s.shear_y = shear_y;
    return s;
}

} // namespace

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    if (!verify_fft_and_hpf()) {
        return 0xDEAD000800000001ULL;
    }

    uint64_t h = glorp_fnv1a64_init();
    SlipShearClassifier clf;

    uint32_t ep_inc_counts[4] = {0, 0, 0, 0};
    uint32_t ep_gross_counts[4] = {0, 0, 0, 0};

    for (uint32_t ep = 0; ep < 4U; ep++) {
        clf.init(0.55f);

        for (uint32_t n = 0; n < EPISODE_SAMPLES; n++) {
            const TactileSample sample = synthesize_episode_sample(ep, n);
            const ClassifierOutput out = clf.push_sample(sample);

            if (out.label == SlipClass::IncipientSlip) ep_inc_counts[ep]++;
            else if (out.label == SlipClass::GrossSlip) ep_gross_counts[ep]++;

            if ((n & 15U) == 0U && n >= static_cast<uint32_t>(FFT_N)) {
                h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(out.label));
                h = glorp_fnv1a64_u64(h, quantize_f32(out.slip_score));
                h = glorp_fnv1a64_u64(h, quantize_f32(out.hf_energy_ratio));
                h = glorp_fnv1a64_u64(h, quantize_f32(out.spectral_centroid_hz));
                h = glorp_fnv1a64_u64(h, quantize_f32(out.shear_ratio));
                h = glorp_fnv1a64_u64(h, quantize_f32(out.cop_velocity));
            }
        }
        clf.destroy();
    }

    // Sanity check: episode 0 remains stable; episode 1 & 2 detect slip
    if (ep_inc_counts[0] != 0U || ep_gross_counts[0] != 0U) {
        return 0xDEAD000800000002ULL;
    }
    if ((ep_inc_counts[1] + ep_gross_counts[1]) == 0U || (ep_inc_counts[2] + ep_gross_counts[2]) == 0U) {
        return 0xDEAD000800000003ULL;
    }

    for (uint32_t ep = 0; ep < 4U; ep++) {
        h = glorp_fnv1a64_u64(h, ep_inc_counts[ep]);
        h = glorp_fnv1a64_u64(h, ep_gross_counts[ep]);
    }

    return h;
}
