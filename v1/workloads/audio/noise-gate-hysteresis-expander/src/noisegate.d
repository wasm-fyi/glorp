module noisegate;

@nogc nothrow:

enum GateState : ubyte {
    CLOSED = 0,
    OPEN   = 1,
    HOLD   = 2,
    RELEASE = 3,
}

struct NoiseGateParams {
    float openThreshLin;
    float closeThreshLin;
    float rangeFloorLin;
    float expanderRatio; // e.g. 4.0 means 4:1 downward expansion below closeThresh
    float attackMs;
    float releaseMs;
    float holdMs;
    float sidechainHpfHz;
}

enum LOOKAHEAD_CAP = 64;

struct StereoNoiseGate {
    NoiseGateParams params;
    float sampleRate;
    float gainAttackAlpha;
    float gainReleaseAlpha;
    float detAttackAlpha;
    float detReleaseAlpha;
    float hpfAlpha;

    uint holdSamples;
    uint holdCounter;
    GateState state;

    float envLevel;
    float currentGain;
    float hpfPrevX;
    float hpfPrevY;

    float[LOOKAHEAD_CAP] delayL;
    float[LOOKAHEAD_CAP] delayR;
    size_t delayIdx;

    uint openCount;
    uint closeCount;
}

// Fast exp(-x) for x >= 0 using Padé/rational + squaring
float fastNegExpf(float x) {
    if (x <= 0.0f) return 1.0f;
    if (x > 20.0f) return 0.0f;
    // Scale down by 2^4 = 16
    float t = x * 0.0625f;
    float e = 1.0f - t + 0.5f * t * t - (1.0f / 6.0f) * t * t * t + (1.0f / 24.0f) * t * t * t * t;
    e *= e;
    e *= e;
    e *= e;
    e *= e;
    return e;
}

// Fast dB to linear: 10^(db/20) = exp(db * ln(10)/20)
float dbToLinear(float db) {
    if (db <= -120.0f) return 0.0f;
    // ln(10)/20 = 0.11512925465
    float x = -db * 0.11512925465f;
    if (x >= 0.0f) return fastNegExpf(x);
    return 1.0f / fastNegExpf(-x);
}

private float coeffFromMs(float ms, float sampleRate) {
    float samples = (ms * 0.001f) * sampleRate;
    if (samples < 1.0f) return 1.0f;
    return 1.0f - fastNegExpf(1.0f / samples);
}

void gateInit(StereoNoiseGate* g, const(NoiseGateParams)* p, float sampleRate) {
    g.params = *p;
    g.sampleRate = sampleRate;
    g.gainAttackAlpha = coeffFromMs(p.attackMs, sampleRate);
    g.gainReleaseAlpha = coeffFromMs(p.releaseMs, sampleRate);
    g.detAttackAlpha = coeffFromMs(0.5f, sampleRate);
    g.detReleaseAlpha = coeffFromMs(18.0f, sampleRate);

    float rc = 1.0f / (6.2831853f * p.sidechainHpfHz);
    float dt = 1.0f / sampleRate;
    g.hpfAlpha = rc / (rc + dt);

    g.holdSamples = cast(uint)((p.holdMs * 0.001f) * sampleRate);
    g.holdCounter = 0;
    g.state = GateState.CLOSED;
    g.envLevel = 0.0f;
    g.currentGain = p.rangeFloorLin;
    g.hpfPrevX = 0.0f;
    g.hpfPrevY = 0.0f;
    g.delayIdx = 0;
    g.openCount = 0;
    g.closeCount = 0;
    for (size_t i = 0; i < LOOKAHEAD_CAP; ++i) {
        g.delayL[i] = 0.0f;
        g.delayR[i] = 0.0f;
    }
}

private float absf(float x) {
    return x < 0.0f ? -x : x;
}

private float expanderTargetGain(float envLevel, const(NoiseGateParams)* p) {
    if (envLevel >= p.closeThreshLin) return 1.0f;
    float r = envLevel / (p.closeThreshLin + 1e-7f);
    if (r < 0.0f) r = 0.0f;
    if (r > 1.0f) r = 1.0f;
    // Apply downward expansion slope (r^expanderRatio)
    float r2 = r * r;
    float expGain = (p.expanderRatio >= 6.0f) ? (r2 * r2 * r2)
                  : (p.expanderRatio >= 4.0f) ? (r2 * r2)
                  : (p.expanderRatio >= 3.0f) ? (r2 * r)
                  : r2;
    if (expGain < p.rangeFloorLin) expGain = p.rangeFloorLin;
    return expGain;
}

void gateProcessSample(StereoNoiseGate* g, float inL, float inR, float* outL, float* outR) {
    // 1. Stereo-linked sidechain with 1-pole HPF rumble filter
    float mono = 0.5f * (inL + inR);
    float sc = g.hpfAlpha * (g.hpfPrevY + mono - g.hpfPrevX);
    g.hpfPrevX = mono;
    g.hpfPrevY = sc;

    float peak = absf(sc);
    float absL = absf(inL);
    float absR = absf(inR);
    float link = absL > absR ? absL : absR;
    float det = peak > (0.5f * link) ? peak : (0.5f * link);

    // 2. Envelope follower
    if (det > g.envLevel) {
        g.envLevel += g.detAttackAlpha * (det - g.envLevel);
    } else {
        g.envLevel += g.detReleaseAlpha * (det - g.envLevel);
    }

    // 3. Dual-threshold hysteresis + hold timer FSM
    float targetGain = g.params.rangeFloorLin;
    final switch (g.state) {
        case GateState.CLOSED:
            if (g.envLevel >= g.params.openThreshLin) {
                g.state = GateState.OPEN;
                g.holdCounter = g.holdSamples;
                g.openCount++;
                targetGain = 1.0f;
            } else {
                targetGain = expanderTargetGain(g.envLevel, &g.params);
            }
            break;

        case GateState.OPEN:
            targetGain = 1.0f;
            if (g.envLevel >= g.params.closeThreshLin) {
                g.holdCounter = g.holdSamples;
            } else if (g.holdCounter > 0) {
                g.holdCounter--;
                g.state = GateState.HOLD;
            } else {
                g.state = GateState.RELEASE;
            }
            break;

        case GateState.HOLD:
            targetGain = 1.0f;
            if (g.envLevel >= g.params.closeThreshLin) {
                g.holdCounter = g.holdSamples;
                g.state = GateState.OPEN;
            } else if (g.holdCounter > 0) {
                g.holdCounter--;
            } else {
                g.state = GateState.RELEASE;
            }
            break;

        case GateState.RELEASE:
            if (g.envLevel >= g.params.openThreshLin) {
                g.state = GateState.OPEN;
                g.holdCounter = g.holdSamples;
                g.openCount++;
                targetGain = 1.0f;
            } else {
                targetGain = expanderTargetGain(g.envLevel, &g.params);
                if (g.currentGain <= targetGain * 1.25f + 1e-4f && g.envLevel < g.params.closeThreshLin * 0.5f) {
                    g.state = GateState.CLOSED;
                    g.closeCount++;
                }
            }
            break;
    }

    // 4. Smooth gain-reduction envelope
    if (targetGain > g.currentGain) {
        g.currentGain += g.gainAttackAlpha * (targetGain - g.currentGain);
    } else {
        g.currentGain += g.gainReleaseAlpha * (targetGain - g.currentGain);
    }

    // 5. Lookahead audio delay line
    float dL = g.delayL[g.delayIdx];
    float dR = g.delayR[g.delayIdx];
    g.delayL[g.delayIdx] = inL;
    g.delayR[g.delayIdx] = inR;
    g.delayIdx = (g.delayIdx + 1) % LOOKAHEAD_CAP;

    *outL = dL * g.currentGain;
    *outR = dR * g.currentGain;
}
