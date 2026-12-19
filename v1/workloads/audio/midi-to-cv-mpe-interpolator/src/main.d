module main;

import mpe;

@nogc nothrow:

extern(C) void* memset(void* dst, int val, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte c = cast(ubyte)val;
    for (size_t i = 0; i < n; i++) d[i] = c;
    return dst;
}

extern(C) void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

private ulong fnv1a64Mix(ulong h, ulong v) {
    h ^= v;
    h *= 0x100000001b3UL;
    return h;
}

private float absf(float x) {
    return x < 0.0f ? -x : x;
}

private bool verifyMpeSpec() {
    MpeEngine eng;
    mpeInit(&eng, 48000.0f, 4.0f, 6.0f);

    // 1. RPN 0x0000: set member channel 1 pitch bend range to 24 semitones
    ubyte[12] rpnMsg = [
        0xB1, 101, 0,   // RPN MSB = 0
        0xB1, 100, 0,   // RPN LSB = 0
        0xB1,   6, 24,  // Data Entry MSB = 24 st
        0x91,  69, 100, // Note On A4 (MIDI 69) on ch 1
    ];
    if (mpeParseStream(&eng, &rpnMsg[0], rpnMsg.length) != 4) return false;
    if (!eng.ch[1].active || eng.ch[1].note != 69) return false;
    if (absf(cvToFreqHz(eng.ch[1].pitchCvCur) - 440.0f) > 0.05f) return false;

    // 2. Bend up +12 semitones (+4096 in 24-st range -> raw 8192 + 4096 = 12288 -> LSB=0, MSB=96)
    ubyte[3] bendUp = [0xE1, 0, 96];
    mpeParseStream(&eng, &bendUp[0], 3);

    // Slew for 2400 samples (50 ms at 48 kHz) -> should converge to A5 (880 Hz)
    for (int i = 0; i < 2400; ++i) {
        mpeStepAudioSample(&eng);
    }
    if (absf(cvToFreqHz(eng.ch[1].pitchCvCur) - 880.0f) > 0.5f) return false;

    return true;
}

extern(C) ulong benchmark() {
    if (!verifyMpeSpec()) return 0xDEAD000600000001UL;

    MpeEngine eng;
    mpeInit(&eng, 48000.0f, 5.0f, 8.0f);

    ubyte[64] msgBuf;
    ulong checksum = 0xcbf29ce484222325UL;

    // Trigger 6 expressive MPE voices (channels 1..6)
    const ubyte[6] chordNotes = [48, 55, 60, 64, 67, 72];
    for (size_t v = 0; v < 6; ++v) {
        ubyte ch = cast(ubyte)(v + 1);
        msgBuf[0] = cast(ubyte)(0x90 | ch);
        msgBuf[1] = chordNotes[v];
        msgBuf[2] = cast(ubyte)(85 + v * 6);
        msgBuf[3] = cast(ubyte)(0xB0 | ch);
        msgBuf[4] = 74;
        msgBuf[5] = cast(ubyte)(40 + v * 12);
        mpeParseStream(&eng, &msgBuf[0], 6);
    }

    // 64 control-rate MPE update frames x 256 audio samples = 16,384 samples
    uint rng = 0x4D50455F;
    for (int frame = 0; frame < 64; ++frame) {
        size_t pos = 0;
        for (size_t v = 0; v < 6; ++v) {
            ubyte ch = cast(ubyte)(v + 1);
            rng = rng * 1664525u + 1013904223u;

            // Per-note microtonal pitch bend curve
            int bend = 8192 + ((frame * 137 + cast(int)(v * 411)) % 1600) - 800;
            if (v == 2 && frame >= 16 && frame < 48) {
                // Smooth +5 semitone expressive slide on voice 3
                bend = 8192 + (frame - 16) * 28;
            }
            msgBuf[pos++] = cast(ubyte)(0xE0 | ch);
            msgBuf[pos++] = cast(ubyte)(bend & 0x7F);
            msgBuf[pos++] = cast(ubyte)((bend >> 7) & 0x7F);

            // Channel pressure (2 bytes)
            ubyte press = cast(ubyte)(30 + ((frame * 5 + cast(int)v * 17) & 63));
            msgBuf[pos++] = cast(ubyte)(0xD0 | ch);
            msgBuf[pos++] = press;

            // CC74 Slide
            ubyte slide = cast(ubyte)((frame * 3 + cast(int)v * 21) & 127);
            msgBuf[pos++] = cast(ubyte)(0xB0 | ch);
            msgBuf[pos++] = 74;
            msgBuf[pos++] = slide;
        }

        // Global master pitch bend on channel 0
        int masterBend = 8192 + ((frame & 15) - 8) * 120;
        msgBuf[pos++] = 0xE0;
        msgBuf[pos++] = cast(ubyte)(masterBend & 0x7F);
        msgBuf[pos++] = cast(ubyte)((masterBend >> 7) & 0x7F);

        if (frame == 48) {
            // Release voice 1 & trigger new high note on voice 1
            msgBuf[pos++] = 0x81;
            msgBuf[pos++] = chordNotes[0];
            msgBuf[pos++] = 64;
            msgBuf[pos++] = 0x91;
            msgBuf[pos++] = 76;
            msgBuf[pos++] = 112;
        }

        mpeParseStream(&eng, &msgBuf[0], pos);

        for (int s = 0; s < 256; ++s) {
            mpeStepAudioSample(&eng);
            if ((s & 7) == 0) {
                for (size_t v = 1; v <= 6; ++v) {
                    int qPitch = cast(int)(eng.ch[v].pitchCvCur * 100000.0f);
                    int qPress = cast(int)(eng.ch[v].pressureCvCur * 100000.0f);
                    int qSlide = cast(int)(eng.ch[v].slideCvCur * 100000.0f);
                    int qHz    = cast(int)(cvToFreqHz(eng.ch[v].pitchCvCur) * 100.0f);
                    checksum = fnv1a64Mix(checksum, cast(ulong)cast(uint)qPitch);
                    checksum = fnv1a64Mix(checksum, cast(ulong)cast(uint)qPress);
                    checksum = fnv1a64Mix(checksum, cast(ulong)cast(uint)qSlide);
                    checksum = fnv1a64Mix(checksum, cast(ulong)cast(uint)qHz);
                }
            }
        }
    }

    return checksum;
}
