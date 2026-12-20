module pitch_epoch;

extern(C) @nogc nothrow:

enum uint SAMPLE_RATE = 16000;
enum uint MIN_LAG = 40;   // 400 Hz max F0
enum uint MAX_LAG = 260;  // ~61.5 Hz min F0
enum uint YIN_WIN = 400;
enum uint MAX_EPOCHS = 256;

struct EpochTrack {
    int[MAX_EPOCHS] pos;
    float[MAX_EPOCHS] period;
    uint count;
}

/// YIN cumulative mean normalized difference pitch period estimator at `center`.
float estimatePitchPeriodYIN(const(float)* pcm, uint pcmLen, uint center, float[MAX_LAG + 2]* cmndBuf) {
    if (center + YIN_WIN + MAX_LAG >= pcmLen) {
        if (pcmLen <= YIN_WIN + MAX_LAG) return 100.0f;
        center = pcmLen - YIN_WIN - MAX_LAG - 1;
    }

    float* cmnd = (*cmndBuf).ptr;
    cmnd[0] = 1.0f;
    float runningSum = 0.0f;

    for (uint tau = 1; tau <= MAX_LAG; tau++) {
        float diffSum = 0.0f;
        for (uint j = 0; j < YIN_WIN; j++) {
            float d = pcm[center + j] - pcm[center + j + tau];
            diffSum += d * d;
        }
        runningSum += diffSum;
        cmnd[tau] = (runningSum > 1e-9f) ? (diffSum * cast(float)tau / runningSum) : 1.0f;
    }

    // Find first local minimum below threshold 0.15
    uint bestTau = 0;
    for (uint tau = MIN_LAG; tau < MAX_LAG; tau++) {
        if (cmnd[tau] < 0.15f) {
            while (tau + 1 < MAX_LAG && cmnd[tau + 1] < cmnd[tau]) {
                tau++;
            }
            bestTau = tau;
            break;
        }
    }

    // Fallback: global minimum in [MIN_LAG, MAX_LAG]
    if (bestTau == 0) {
        float bestVal = 1e9f;
        bestTau = MIN_LAG;
        for (uint tau = MIN_LAG; tau <= MAX_LAG; tau++) {
            if (cmnd[tau] < bestVal) {
                bestVal = cmnd[tau];
                bestTau = tau;
            }
        }
    }

    // Parabolic interpolation around bestTau
    if (bestTau > MIN_LAG && bestTau < MAX_LAG) {
        float s0 = cmnd[bestTau - 1];
        float s1 = cmnd[bestTau];
        float s2 = cmnd[bestTau + 1];
        float denom = 2.0f * (2.0f * s1 - s2 - s0);
        if (denom > 1e-6f || denom < -1e-6f) {
            float delta = (s2 - s0) / denom;
            if (delta > -0.5f && delta < 0.5f) {
                return cast(float)bestTau + delta;
            }
        }
    }
    return cast(float)bestTau;
}

/// Extract pitch-synchronous glottal closure / peak epochs across the input signal.
void extractPitchEpochs(const(float)* pcm, uint pcmLen, EpochTrack* track, float[MAX_LAG + 2]* cmndBuf) {
    track.count = 0;
    if (pcmLen < YIN_WIN + MAX_LAG) return;

    float t0 = estimatePitchPeriodYIN(pcm, pcmLen, 0, cmndBuf);
    // Find initial peak in [0, int(t0)]
    uint firstLim = cast(uint)(t0 + 0.5f);
    if (firstLim >= pcmLen) firstLim = pcmLen - 1;
    uint bestIdx = 0;
    float bestVal = -1e9f;
    for (uint i = 0; i <= firstLim; i++) {
        if (pcm[i] > bestVal) {
            bestVal = pcm[i];
            bestIdx = i;
        }
    }

    track.pos[0] = cast(int)bestIdx;
    track.period[0] = t0;
    track.count = 1;

    uint cur = bestIdx;
    while (track.count < MAX_EPOCHS) {
        float localT0 = estimatePitchPeriodYIN(pcm, pcmLen, cur, cmndBuf);
        uint lo = cur + cast(uint)(localT0 * 0.72f);
        uint hi = cur + cast(uint)(localT0 * 1.28f);
        if (lo >= pcmLen) break;
        if (hi >= pcmLen) hi = pcmLen - 1;

        uint pk = lo;
        float pkVal = -1e9f;
        for (uint i = lo; i <= hi; i++) {
            if (pcm[i] > pkVal) {
                pkVal = pcm[i];
                pk = i;
            }
        }
        uint idx = track.count;
        track.pos[idx] = cast(int)pk;
        track.period[idx - 1] = cast(float)(pk - cur);
        track.period[idx] = localT0;
        track.count = idx + 1;
        cur = pk;
    }

    if (track.count > 1) {
        track.period[track.count - 1] = track.period[track.count - 2];
    }
}
