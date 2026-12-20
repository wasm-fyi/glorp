module mpe;

@nogc nothrow:

struct MpeChannel {
    ubyte note;
    ubyte velocity;
    bool active;
    short pitchBend14;   // -8192 .. +8191
    ubyte pressure7;     // 0 .. 127
    ubyte slide7;        // CC74: 0 .. 127
    float pitchRangeSt;  // Pitch bend sensitivity in semitones (default 48 for member, 2 for master)
    ubyte rpnMsb;
    ubyte rpnLsb;
    ubyte dataMsb;

    // One-pole exponential slew limiter states (smoothed at 48 kHz)
    float pitchCvCur;    // 1V/Octave relative to C4 (MIDI 60)
    float pressureCvCur; // [0.0, 1.0]
    float slideCvCur;    // [0.0, 1.0]
}

struct MpeEngine {
    MpeChannel[16] ch;
    ubyte masterChannel;
    ubyte memberCount;
    float pitchSlewAlpha;
    float exprSlewAlpha;
}

// Fast accurate 2^x via integer exponent + degree-5 minimax polynomial on [0, 1)
float fastExp2f(float x) {
    if (x < -126.0f) return 0.0f;
    if (x > 127.0f) x = 127.0f;

    int k = cast(int)x;
    if (x < 0.0f && cast(float)k != x) {
        k -= 1;
    }
    float f = x - cast(float)k;

    // 2^f on [0, 1)
    float p = 1.0f + f * (0.69314718f + f * (0.24022651f + f * (0.05550411f + f * (0.00961813f + f * 0.00133336f))));

    // Multiply by 2^k via IEEE-754 exponent bits
    int expBits = (k + 127) << 23;
    float pow2k = *cast(float*)&expBits;
    return p * pow2k;
}

void mpeInit(MpeEngine* eng, float sampleRate, float pitchSlewMs, float exprSlewMs) {
    eng.masterChannel = 0;
    eng.memberCount = 15;

    float pitchSamples = (pitchSlewMs * 0.001f) * sampleRate;
    float exprSamples = (exprSlewMs * 0.001f) * sampleRate;
    eng.pitchSlewAlpha = pitchSamples > 1.0f ? (1.0f - fastExp2f(-1.442695f / pitchSamples)) : 1.0f;
    eng.exprSlewAlpha = exprSamples > 1.0f ? (1.0f - fastExp2f(-1.442695f / exprSamples)) : 1.0f;

    for (size_t c = 0; c < 16; ++c) {
        eng.ch[c].note = 60;
        eng.ch[c].velocity = 0;
        eng.ch[c].active = false;
        eng.ch[c].pitchBend14 = 0;
        eng.ch[c].pressure7 = 0;
        eng.ch[c].slide7 = 64;
        eng.ch[c].pitchRangeSt = (c == 0) ? 2.0f : 48.0f;
        eng.ch[c].rpnMsb = 127;
        eng.ch[c].rpnLsb = 127;
        eng.ch[c].dataMsb = 0;
        eng.ch[c].pitchCvCur = 0.0f;
        eng.ch[c].pressureCvCur = 0.0f;
        eng.ch[c].slideCvCur = 64.0f / 127.0f;
    }
}

void mpeHandleMessage(MpeEngine* eng, ubyte status, ubyte d1, ubyte d2) {
    ubyte type = status & 0xF0;
    ubyte chan = status & 0x0F;
    MpeChannel* c = &eng.ch[chan];

    switch (type) {
        case 0x80: // Note Off
            if (c.note == (d1 & 0x7F)) {
                c.active = false;
                c.velocity = 0;
            }
            break;

        case 0x90: { // Note On
            ubyte vel = d2 & 0x7F;
            ubyte note = d1 & 0x7F;
            if (vel == 0) {
                if (c.note == note) {
                    c.active = false;
                    c.velocity = 0;
                }
            } else {
                // Snap pitch CV on fresh note trigger to avoid glide from previous note
                c.note = note;
                c.velocity = vel;
                c.active = true;
                float masterBendSt = (cast(float)eng.ch[eng.masterChannel].pitchBend14 / 8192.0f) * eng.ch[eng.masterChannel].pitchRangeSt;
                float noteBendSt = (cast(float)c.pitchBend14 / 8192.0f) * c.pitchRangeSt;
                c.pitchCvCur = (cast(float)note - 60.0f + masterBendSt + noteBendSt) / 12.0f;
            }
            break;
        }

        case 0xB0: { // Control Change
            ubyte cc = d1 & 0x7F;
            ubyte val = d2 & 0x7F;
            if (cc == 74) {
                c.slide7 = val;
            } else if (cc == 100) {
                c.rpnLsb = val;
            } else if (cc == 101) {
                c.rpnMsb = val;
            } else if (cc == 6) {
                c.dataMsb = val;
                // RPN 0x0000: Pitch Bend Sensitivity (MSB = semitones)
                if (c.rpnMsb == 0 && c.rpnLsb == 0) {
                    c.pitchRangeSt = cast(float)val;
                }
            } else if (cc == 38) {
                if (c.rpnMsb == 0 && c.rpnLsb == 0) {
                    c.pitchRangeSt = cast(float)c.dataMsb + (cast(float)val * 0.01f);
                }
            } else if (cc == 123) {
                c.active = false;
            }
            break;
        }

        case 0xD0: // Channel Pressure (2-byte message, d1 = pressure)
            c.pressure7 = d1 & 0x7F;
            break;

        case 0xE0: { // Pitch Bend (14-bit LSB, MSB)
            int raw = (cast(int)(d1 & 0x7F)) | ((cast(int)(d2 & 0x7F)) << 7);
            c.pitchBend14 = cast(short)(raw - 8192);
            break;
        }

        default:
            break;
    }
}

size_t mpeParseStream(MpeEngine* eng, const(ubyte)* stream, size_t len) {
    size_t i = 0;
    size_t msgCount = 0;
    while (i < len) {
        ubyte status = stream[i++];
        if ((status & 0x80) == 0) continue;
        ubyte type = status & 0xF0;
        if (type == 0xC0 || type == 0xD0) {
            if (i >= len) break;
            ubyte d1 = stream[i++];
            mpeHandleMessage(eng, status, d1, 0);
            msgCount++;
        } else if (type >= 0x80 && type <= 0xE0) {
            if (i + 1 >= len) break;
            ubyte d1 = stream[i++];
            ubyte d2 = stream[i++];
            mpeHandleMessage(eng, status, d1, d2);
            msgCount++;
        }
    }
    return msgCount;
}

void mpeStepAudioSample(MpeEngine* eng) {
    const float masterBendSt = (cast(float)eng.ch[eng.masterChannel].pitchBend14 / 8192.0f) * eng.ch[eng.masterChannel].pitchRangeSt;
    const float pAlpha = eng.pitchSlewAlpha;
    const float eAlpha = eng.exprSlewAlpha;

    for (size_t idx = 1; idx < 16; ++idx) {
        MpeChannel* c = &eng.ch[idx];
        float noteBendSt = (cast(float)c.pitchBend14 / 8192.0f) * c.pitchRangeSt;
        float pitchTarget = (cast(float)c.note - 60.0f + masterBendSt + noteBendSt) / 12.0f;
        float pressTarget = c.active ? (cast(float)c.pressure7 / 127.0f) : 0.0f;
        float slideTarget = cast(float)c.slide7 / 127.0f;

        c.pitchCvCur += pAlpha * (pitchTarget - c.pitchCvCur);
        c.pressureCvCur += eAlpha * (pressTarget - c.pressureCvCur);
        c.slideCvCur += eAlpha * (slideTarget - c.slideCvCur);
    }
}

float cvToFreqHz(float pitchCv1VOct) {
    // C4 (pitchCv = 0) -> 440 * 2^(-9/12) = 261.625565 Hz
    return 440.0f * fastExp2f(pitchCv1VOct - 0.75f);
}
