#include <stdint.h>
#include "glorp_shim.h"
#include "sid6581.hpp"

using namespace sid;

static Sid6581 g_sid;

// PAL C64 16-bit SID frequency table for a musical minor scale
static constexpr uint16_t NOTE_FREQ[16] = {
    2188, 2456, 2602, 2920, 3278, 3473, 3898, 4376,
    4912, 5204, 5841, 6556, 6946, 7796, 8752, 9824,
};

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    g_sid.reset();

    // Global filter: Low-pass + Band-pass on voices 0 & 1, volume 15
    g_sid.write_reg(23, 0xA3); // res=10, route V1 + V2 through filter
    g_sid.write_reg(24, 0x3F); // LP + BP + max volume 15

    // Voice 0: Sawtooth bassline (AD=0x16, SR=0xA4)
    g_sid.write_reg(5, 0x16);
    g_sid.write_reg(6, 0xA4);

    // Voice 1: Pulse + Hard Sync lead (AD=0x05, SR=0xC3)
    g_sid.write_reg(12, 0x05);
    g_sid.write_reg(13, 0xC3);

    // Voice 2: Ring-modulated triangle bell / noise snare (AD=0x04, SR=0x42)
    g_sid.write_reg(19, 0x04);
    g_sid.write_reg(20, 0x42);

    uint64_t h = glorp_fnv1a64_init();
    uint32_t non_zero = 0;

    static constexpr uint32_t NUM_FRAMES = 48;
    static constexpr uint32_t SAMPLES_PER_FRAME = 440;
    static constexpr uint32_t SID_CYCLES_PER_SAMPLE = 22;

    for (uint32_t frame = 0; frame < NUM_FRAMES; ++frame) {
        // Update filter cutoff sweep (11-bit)
        uint16_t fc = static_cast<uint16_t>(300 + ((frame * 53) % 1400));
        g_sid.write_reg(21, static_cast<uint8_t>(fc & 0x07u));
        g_sid.write_reg(22, static_cast<uint8_t>(fc >> 3));

        // Voice 0 bassline note trigger every 4 frames
        uint16_t f0 = NOTE_FREQ[(frame >> 2) & 7u] >> 1;
        g_sid.write_reg(0, static_cast<uint8_t>(f0 & 0xffu));
        g_sid.write_reg(1, static_cast<uint8_t>(f0 >> 8));
        uint8_t gate0 = ((frame & 3u) == 3u) ? 0x00u : 0x01u;
        g_sid.write_reg(4, 0x20u | gate0); // Sawtooth

        // Voice 1 PWM sweep + arpeggio + hard sync to Voice 0
        uint16_t f1 = NOTE_FREQ[(frame * 3) & 15u];
        uint16_t pw1 = static_cast<uint16_t>(512 + ((frame * 137) & 0x07ffu));
        g_sid.write_reg(7, static_cast<uint8_t>(f1 & 0xffu));
        g_sid.write_reg(8, static_cast<uint8_t>(f1 >> 8));
        g_sid.write_reg(9, static_cast<uint8_t>(pw1 & 0xffu));
        g_sid.write_reg(10, static_cast<uint8_t>(pw1 >> 8));
        uint8_t gate1 = ((frame & 7u) == 7u) ? 0x00u : 0x01u;
        g_sid.write_reg(11, 0x42u | gate1); // Pulse + Sync

        // Voice 2 alternates ring-mod triangle bell and noise percussion
        uint16_t f2 = NOTE_FREQ[(frame + 5) & 15u] + 13;
        g_sid.write_reg(14, static_cast<uint8_t>(f2 & 0xffu));
        g_sid.write_reg(15, static_cast<uint8_t>(f2 >> 8));
        if ((frame & 3u) == 2u) {
            g_sid.write_reg(18, 0x81u); // Noise + Gate
        } else {
            g_sid.write_reg(18, 0x15u); // Triangle + RingMod + Gate
        }

        for (uint32_t s = 0; s < SAMPLES_PER_FRAME; ++s) {
            g_sid.clock_cycles(SID_CYCLES_PER_SAMPLE);
            int16_t pcm = g_sid.sample();
            if (pcm != 0) non_zero++;
            h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(static_cast<uint16_t>(pcm)));
        }
    }

    if (non_zero == 0) return 0;
    h = glorp_fnv1a64_bytes(h, g_sid.regs, sizeof(g_sid.regs));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(g_sid.voices[0].acc ^ g_sid.voices[2].lfsr));
    return h;
}
