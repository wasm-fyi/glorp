#include "glorp_shim.h"
#include "dsp56k.hpp"
#include "kiss_fft.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

namespace {

dsp56k::Dsp56001 g_dsp;
int32_t g_sig_a[512];
int32_t g_sig_b[512];
int16_t g_stereo_pcm[512 * 2];

void generateSignals() {
    // Synthesize multi-tone + chirp audio signal in Q1.23 fixed-point [-8388607..+8388607]
    for (int i = 0; i < 512; i++) {
        double t = static_cast<double>(i) / 48000.0;
        double s1 = 0.45 * sin(2.0 * 3.14159265358979 * 1000.0 * t);
        double s2 = 0.30 * sin(2.0 * 3.14159265358979 * 9500.0 * t); // High-freq component for FIR attenuation
        double s3 = 0.15 * cos(2.0 * 3.14159265358979 * 3200.0 * t);
        double mix = s1 + s2 + s3;
        g_sig_a[i] = static_cast<int32_t>(mix * 8388607.0);
        // Echo / plant target for LMS adaptive filter
        g_sig_b[i] = static_cast<int32_t>((0.6 * s1 + 0.25 * s3) * 8388607.0);
    }
}

} // namespace

extern "C" uint64_t benchmark() {
    glorp_heap_reset();
    generateSignals();

    XXH64_state_t* hash = XXH64_createState();
    XXH64_reset(hash, 0x9E3779B97F4A7C15ULL);

    // 1. 32-tap FIR low-pass filter on 384 samples + SIMD stereo PCM packing + KissFFT spectrum cross-check
    uint32_t fir_off = 0, fir_len = 0;
    dsp56k::loadAndRunFirProgram(g_dsp, g_sig_a, 384, &fir_off, &fir_len);
    XXH64_update(hash, &g_dsp.x_mem[fir_off], fir_len * sizeof(uint32_t));
    XXH64_update(hash, &g_dsp.cycles, sizeof(g_dsp.cycles));
    XXH64_update(hash, &g_dsp.mac_ops, sizeof(g_dsp.mac_ops));
    XXH64_update(hash, &g_dsp.parallel_moves, sizeof(g_dsp.parallel_moves));

    // Analyze FIR output with KissFFT (64-pt complex FFT) to verify spectral peak/energy
    kiss_fft_cfg fft_cfg = kiss_fft_alloc(64, 0, nullptr, nullptr);
    kiss_fft_cpx fft_in[64]{};
    kiss_fft_cpx fft_out[64]{};
    for (int i = 0; i < 64; i++) {
        int32_t q23 = dsp56k::Dsp56001::signExtend24(g_dsp.x_mem[fir_off + 64 + i]);
        fft_in[i].r = static_cast<float>(q23) / 8388608.0f;
        fft_in[i].i = 0.0f;
    }
    kiss_fft(fft_cfg, fft_in, fft_out);
    uint64_t spec_quant = 0;
    for (int k = 0; k < 32; k++) {
        float mag2 = fft_out[k].r * fft_out[k].r + fft_out[k].i * fft_out[k].i;
        int32_t q = static_cast<int32_t>(mag2 * 1024.0f);
        spec_quant = spec_quant * 1315423911ULL + static_cast<uint64_t>(q);
    }
    XXH64_update(hash, &spec_quant, sizeof(spec_quant));
    kiss_fft_free(fft_cfg);

    // 2. Biquad IIR filter
    uint32_t biq_off = 0;
    dsp56k::loadAndRunBiquadProgram(g_dsp, g_sig_a, 256, &biq_off);
    XXH64_update(hash, &g_dsp.y_mem[biq_off], 256 * sizeof(uint32_t));
    dsp56k::simdPackStereo24To16(&g_dsp.x_mem[0x0100], &g_dsp.y_mem[biq_off], g_stereo_pcm, 256);
    XXH64_update(hash, g_stereo_pcm, 256 * 2 * sizeof(int16_t));

    // 3. 64-point Radix-2 DIT FFT on DSP56001 with bit-reversed AGU (M0=0)
    int32_t fft_sig[64];
    for (int i = 0; i < 64; i++) {
        fft_sig[i] = g_sig_a[i] >> 2;
    }
    dsp56k::loadAndRunFftProgram(g_dsp, fft_sig, 64);
    XXH64_update(hash, &g_dsp.x_mem[0], 64 * sizeof(uint32_t));
    XXH64_update(hash, &g_dsp.y_mem[0], 64 * sizeof(uint32_t));
    XXH64_update(hash, &g_dsp.mac_ops, sizeof(g_dsp.mac_ops));

    // 4. 16-tap LMS adaptive echo canceller
    dsp56k::loadAndRunLmsProgram(g_dsp, g_sig_a, g_sig_b, 128);
    XXH64_update(hash, &g_dsp.y_mem[0x0100], 16 * sizeof(uint32_t));  // Adapted tap weights
    XXH64_update(hash, &g_dsp.x_mem[0x0400], 128 * sizeof(uint32_t)); // Residual error trace
    XXH64_update(hash, &g_dsp.limit_events, sizeof(g_dsp.limit_events));
    XXH64_update(hash, &g_dsp.cycles, sizeof(g_dsp.cycles));

    uint64_t digest = XXH64_digest(hash);
    XXH64_freeState(hash);
    return digest;
}
