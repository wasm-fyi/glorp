#include <math.h>
#include <stddef.h>
#include <stdint.h>

#include "delay_line.hpp"
#include "fir_convolver.hpp"
#include "glorp_shim.h"
#include "hrtf_database.hpp"
#include "kiss_fftr.h"
#include "scene_engine.hpp"

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

namespace {

using namespace glorp_binaural;

// Acoustic physics self-check using KissFFT:
// Verify that a sound source positioned at +90 deg (directly right) exhibits:
//   1. Positive left-ear ITD (left ear delayed by ~0.6-0.7 ms = ~27-31 samples)
//   2. Positive high-frequency ILD (right ear energy > left ear energy above 2 kHz)
static uint64_t verify_binaural_physics(const KemarHrtfDatabase &db) {
    alignas(16) float h_l[HRIR_TAPS];
    alignas(16) float h_r[HRIR_TAPS];
    float itd_l = 0.0f;
    float itd_r = 0.0f;

    // +90 deg right azimuth, 0 deg elevation
    db.interpolate_hrir(1.5707963268f, 0.0f, h_l, h_r, itd_l, itd_r);
    if (!(itd_l > 20.0f && itd_r == 0.0f)) {
        return 0xDEAD0001ULL;
    }

    kiss_fftr_cfg fwd = kiss_fftr_alloc(HRTF_FFT_SIZE, 0, nullptr, nullptr);
    if (!fwd) return 0xDEAD0002ULL;

    float pad_l[HRTF_FFT_SIZE] = {};
    float pad_r[HRTF_FFT_SIZE] = {};
    for (int i = 0; i < HRIR_TAPS; ++i) {
        pad_l[i] = h_l[i];
        pad_r[i] = h_r[i];
    }

    kiss_fft_cpx spec_l[HRTF_NUM_BINS];
    kiss_fft_cpx spec_r[HRTF_NUM_BINS];
    kiss_fftr(fwd, pad_l, spec_l);
    kiss_fftr(fwd, pad_r, spec_r);
    kiss_fftr_free(fwd);

    float hf_energy_l = 0.0f;
    float hf_energy_r = 0.0f;
    // Bins 12..80 correspond to ~2 kHz .. ~13.8 kHz
    for (int k = 12; k <= 80; ++k) {
        hf_energy_l += spec_l[k].r * spec_l[k].r + spec_l[k].i * spec_l[k].i;
        hf_energy_r += spec_r[k].r * spec_r[k].r + spec_r[k].i * spec_r[k].i;
    }

    // Contralateral head shadowing must significantly attenuate high frequencies
    if (!(hf_energy_r > hf_energy_l * 2.5f)) {
        return 0xDEAD0003ULL;
    }

    const int32_t ild_db_x100 = __builtin_wasm_trunc_saturate_s_i32_f32(
        1000.0f * logf(hf_energy_r / (hf_energy_l + 1e-9f)) * 0.4342944819f);
    const int32_t itd_x100 = __builtin_wasm_trunc_saturate_s_i32_f32(itd_l * 100.0f);

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(static_cast<uint32_t>(ild_db_x100)));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(static_cast<uint32_t>(itd_x100)));
    return h;
}

}  // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    KemarHrtfDatabase db;
    if (!db.build()) return 0xDEAD1001ULL;

    const uint64_t phys_hash = verify_binaural_physics(db);
    if ((phys_hash >> 16) == 0xDEADULL) return phys_hash;

    BinauralScene scene(&db);
    if (!scene.init()) return 0xDEAD1002ULL;

    // 72 hops * 64 samples = 4608 stereo samples (~104.5 ms at 44.1 kHz)
    // across 16 moving 3D voices (12 direct + 4 early room reflections)
    const RenderTelemetry tel = scene.render(72);

    if (!(tel.rms_left > 0.005f && tel.rms_right > 0.005f)) {
        return 0xDEAD1003ULL;
    }

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, db.table_digest());
    h = glorp_fnv1a64_u64(h, phys_hash);
    h = glorp_fnv1a64_u64(h, tel.pcm_hash);
    h = glorp_fnv1a64_u64(
        h, static_cast<uint32_t>(__builtin_wasm_trunc_saturate_s_i32_f32(tel.rms_left * 100000.0f)));
    h = glorp_fnv1a64_u64(
        h, static_cast<uint32_t>(__builtin_wasm_trunc_saturate_s_i32_f32(tel.rms_right * 100000.0f)));
    h = glorp_fnv1a64_u64(
        h, static_cast<uint32_t>(__builtin_wasm_trunc_saturate_s_i32_f32(tel.mean_itd_samples * 1000.0f)));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(static_cast<uint32_t>(tel.clipped_samples)));
    return h;
}
