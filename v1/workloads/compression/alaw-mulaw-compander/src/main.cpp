#include "glorp_shim.h"
#include "g711.hpp"
#include <math.h>
#include <stddef.h>
#include <stdint.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

static void synthesize_pcm(int16_t *pcm, size_t n) {
    uint64_t rng = 0x517cc1b727220a95ULL;
    size_t quarter = n / 4;

    /* Segment 0: High-amplitude dual-tone DTMF-style harmonic waveform */
    for (size_t i = 0; i < quarter; ++i) {
        double t = static_cast<double>(i) / 8000.0;
        double s = 0.55 * sin(2.0 * M_PI * 697.0 * t) + 0.40 * sin(2.0 * M_PI * 1336.0 * t);
        int32_t v = static_cast<int32_t>(s * 24000.0);
        if (v > 32767) v = 32767;
        if (v < -32768) v = -32768;
        pcm[i] = static_cast<int16_t>(v);
    }

    /* Segment 1: Linear FM swept chirp */
    for (size_t i = quarter; i < 2 * quarter; ++i) {
        double u = static_cast<double>(i - quarter) / static_cast<double>(quarter);
        double phase = 2.0 * M_PI * (120.0 * u + 1400.0 * u * u);
        double env = 0.25 + 0.70 * sin(M_PI * u);
        int32_t v = static_cast<int32_t>(env * sin(phase) * 20000.0);
        pcm[i] = static_cast<int16_t>(v);
    }

    /* Segment 2: Quiet decaying speech-like formant tail (tests low-level logarithmic precision) */
    for (size_t i = 2 * quarter; i < 3 * quarter; ++i) {
        double u = static_cast<double>(i - 2 * quarter) / static_cast<double>(quarter);
        double env = 1.0 / (1.0 + 18.0 * u);
        double carrier = sin(2.0 * M_PI * 28.0 * u) + 0.5 * cos(2.0 * M_PI * 63.0 * u);
        int32_t v = static_cast<int32_t>(env * carrier * 3600.0);
        pcm[i] = static_cast<int16_t>(v);
    }

    /* Segment 3: Transients, dithered pulses, and ITU-T boundary extremes */
    for (size_t i = 3 * quarter; i < n; ++i) {
        uint64_t r = glorp_splitmix64(&rng);
        int32_t v = static_cast<int32_t>(static_cast<int16_t>(r & 0xFFFFu)) / 4;
        if ((i & 31u) == 0u) {
            v = ((i & 32u) != 0u) ? 31500 : -31500;
        }
        pcm[i] = static_cast<int16_t>(v);
    }

    /* Inject explicit boundary test samples at the end of segment 3 */
    static constexpr int16_t kEdges[8] = {-32768, -32635, -1024, -1, 0, 1, 1024, 32767};
    for (size_t k = 0; k < 8; ++k) {
        pcm[n - 8 + k] = kEdges[k];
    }
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    static constexpr size_t N = 4096;
    static constexpr size_t FRAME = 160;

    int16_t *pcm = new int16_t[N];
    uint8_t *alaw = new uint8_t[N];
    uint8_t *ulaw = new uint8_t[N];
    int16_t *dec_a = new int16_t[N];
    int16_t *dec_u = new int16_t[N];

    synthesize_pcm(pcm, N);

    /* Build cross-law transcoding tables dynamically via decode -> encode composition */
    uint8_t a2u[256];
    uint8_t u2a[256];
    for (int i = 0; i < 256; ++i) {
        a2u[i] = g711::encode_ulaw(g711::kBaseTables.alaw_decode[i]);
        u2a[i] = g711::encode_alaw(g711::kBaseTables.ulaw_decode[i]);
    }

    /* Compress linear PCM -> 8-bit A-law and mu-law, then reconstruct */
    for (size_t i = 0; i < N; ++i) {
        uint8_t ac = g711::encode_alaw(pcm[i]);
        uint8_t uc = g711::encode_ulaw(pcm[i]);
        alaw[i] = ac;
        ulaw[i] = uc;
        dec_a[i] = g711::kBaseTables.alaw_decode[ac];
        dec_u[i] = g711::kBaseTables.ulaw_decode[uc];
    }

    g711::SnrStats stats_a = g711::measure_snr(pcm, dec_a, N, FRAME);
    g711::SnrStats stats_u = g711::measure_snr(pcm, dec_u, N, FRAME);

    /* Verify G.711 quality invariants (both laws achieve >= 30 dB overall SNR on speech/tones) */
    uint32_t ok_flags = 0;
    if (stats_a.snr_db >= 30.0 && stats_u.snr_db >= 30.0) ok_flags |= 1u;
    if (stats_a.seg_snr_db >= 28.0 && stats_u.seg_snr_db >= 28.0) ok_flags |= 2u;
    if (g711::kBaseTables.alaw_decode[g711::encode_alaw(0)] != 0) ok_flags |= 4u; /* A-law mid-riser has no zero level */
    if (g711::kBaseTables.ulaw_decode[g711::encode_ulaw(0)] == 0) ok_flags |= 8u; /* mu-law mid-tread has exact zero */

    /* Cross-transcode A-law -> mu-law -> linear and verify closeness */
    uint64_t transcode_hash = glorp_fnv1a64_init();
    for (size_t i = 0; i < N; i += 4) {
        uint8_t via_u = a2u[alaw[i]];
        uint8_t via_a = u2a[ulaw[i]];
        int16_t rec_u = g711::kBaseTables.ulaw_decode[via_u];
        int16_t rec_a = g711::kBaseTables.alaw_decode[via_a];
        transcode_hash = glorp_fnv1a64_u64(transcode_hash,
            (static_cast<uint64_t>(static_cast<uint16_t>(rec_u)) << 16) |
            static_cast<uint64_t>(static_cast<uint16_t>(rec_a)));
    }

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_bytes(h, alaw, N);
    h = glorp_fnv1a64_bytes(h, ulaw, N);
    h = glorp_fnv1a64_bytes(h, dec_a, N * sizeof(int16_t));
    h = glorp_fnv1a64_bytes(h, dec_u, N * sizeof(int16_t));
    h = glorp_fnv1a64_u64(h, transcode_hash);
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(static_cast<int64_t>(stats_a.snr_db * 1000.0)));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(static_cast<int64_t>(stats_u.snr_db * 1000.0)));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(static_cast<int64_t>(stats_a.seg_snr_db * 1000.0)));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(static_cast<int64_t>(stats_u.seg_snr_db * 1000.0)));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(stats_a.max_abs_err));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(stats_u.max_abs_err));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(ok_flags));

    delete[] dec_u;
    delete[] dec_a;
    delete[] ulaw;
    delete[] alaw;
    delete[] pcm;

    return h;
}
