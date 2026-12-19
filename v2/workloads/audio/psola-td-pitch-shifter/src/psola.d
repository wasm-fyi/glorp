module psola;

import pitch_epoch;

extern(C) @nogc nothrow {
    double cos(double x);
    double sin(double x);
    void* memcpy(void* dst, const(void)* src, size_t n);
    void* memset(void* dst, int c, size_t n);
}

@nogc nothrow:

enum double PI_D = 3.14159265358979323846;
enum uint MAX_PCM = 8192;
enum uint MAX_GRAIN = 600;

struct PsolaWorkspace {
    EpochTrack epochs;
    float[MAX_LAG + 2] cmnd;
    float[MAX_GRAIN] grain;
    float[MAX_PCM] normAcc;
}

/// Find nearest analysis epoch index for target time `tSyn` and return (epochIdx, localPeriod).
struct EpochLookup {
    uint idx;
    float period;
}

private EpochLookup findNearestEpoch(const(EpochTrack)* tr, float tSyn, uint hintIdx) {
    uint n = tr.count;
    if (n == 0) return EpochLookup(0, 100.0f);
    uint i = hintIdx;
    if (i >= n) i = n - 1;
    while (i + 1 < n) {
        float dCur = tSyn - cast(float)tr.pos[i];
        if (dCur < 0.0f) dCur = -dCur;
        float dNxt = tSyn - cast(float)tr.pos[i + 1];
        if (dNxt < 0.0f) dNxt = -dNxt;
        if (dNxt <= dCur) {
            i++;
        } else {
            break;
        }
    }
    return EpochLookup(i, tr.period[i]);
}

/// Execute TD-PSOLA pitch shifting while preserving vocal formant spectral envelope.
uint runTdPsola(
    PsolaWorkspace* ws,
    const(float)* inPcm,
    uint pcmLen,
    float pitchRatio,
    float* outPcm
) {
    extractPitchEpochs(inPcm, pcmLen, &ws.epochs, &ws.cmnd);
    if (ws.epochs.count < 2) return 0;

    memset(outPcm, 0, pcmLen * float.sizeof);
    memset(ws.normAcc.ptr, 0, pcmLen * float.sizeof);

    float tSyn = cast(float)ws.epochs.pos[0];
    uint hint = 0;
    uint synMarks = 0;

    while (tSyn < cast(float)pcmLen) {
        EpochLookup lk = findNearestEpoch(&ws.epochs, tSyn, hint);
        hint = lk.idx;

        int anaCenter = ws.epochs.pos[lk.idx];
        float anaPeriod = lk.period;
        if (anaPeriod < 32.0f) anaPeriod = 32.0f;
        if (anaPeriod > 280.0f) anaPeriod = 280.0f;

        int halfWin = cast(int)(anaPeriod + 0.5f);
        int winLen = 2 * halfWin + 1;
        if (winLen > cast(int)MAX_GRAIN) {
            halfWin = (cast(int)MAX_GRAIN - 1) / 2;
            winLen = 2 * halfWin + 1;
        }

        // Stage raw analysis grain using bulk-memory copy when fully inside bounds
        int anaStart = anaCenter - halfWin;
        if (anaStart >= 0 && anaStart + winLen <= cast(int)pcmLen) {
            memcpy(ws.grain.ptr, inPcm + anaStart, cast(size_t)winLen * float.sizeof);
        } else {
            for (int k = 0; k < winLen; k++) {
                int srcIdx = anaStart + k;
                ws.grain[k] = (srcIdx >= 0 && srcIdx < cast(int)pcmLen) ? inPcm[srcIdx] : 0.0f;
            }
        }

        // Apply symmetric Hann window and overlap-add at synthesis pitch mark
        int synCenter = cast(int)(tSyn + 0.5f);
        double invDenom = 1.0 / cast(double)(winLen - 1);
        for (int k = 0; k < winLen; k++) {
            double w = 0.5 * (1.0 - cos(2.0 * PI_D * cast(double)k * invDenom));
            int dstIdx = synCenter - halfWin + k;
            if (dstIdx >= 0 && dstIdx < cast(int)pcmLen) {
                float wf = cast(float)w;
                outPcm[dstIdx] += ws.grain[k] * wf;
                ws.normAcc[dstIdx] += wf;
            }
        }

        tSyn += anaPeriod / pitchRatio;
        synMarks++;
    }

    for (uint i = 0; i < pcmLen; i++) {
        if (ws.normAcc[i] > 1e-4f) {
            outPcm[i] /= ws.normAcc[i];
        }
    }

    return synMarks;
}
