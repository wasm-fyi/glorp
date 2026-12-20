module main;

import math_simd;
import transformer;

extern(C) @nogc nothrow:

__gshared CrossEncoderModel g_model = void;
__gshared CrossEncoderWorkspace g_ws = void;

private ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15UL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

private float fabsF(float x) {
    return x < 0.0f ? -x : x;
}

private void buildPairSequence(
    const(ushort)* queryToks,
    uint qLen,
    const(ushort)* docToks,
    uint dLen,
    ushort* outTokens,
    ubyte* outSegs,
    ubyte* outMask
) {
    for (uint i = 0; i < SEQ_LEN; i++) {
        outTokens[i] = PAD_ID;
        outSegs[i] = 1;
        outMask[i] = 0;
    }
    uint idx = 0;
    outTokens[idx] = CLS_ID;
    outSegs[idx] = 0;
    outMask[idx] = 1;
    idx++;

    for (uint i = 0; i < qLen && idx < SEQ_LEN - 2; i++) {
        outTokens[idx] = queryToks[i];
        outSegs[idx] = 0;
        outMask[idx] = 1;
        idx++;
    }
    outTokens[idx] = SEP_ID;
    outSegs[idx] = 0;
    outMask[idx] = 1;
    idx++;

    for (uint i = 0; i < dLen && idx < SEQ_LEN - 1; i++) {
        outTokens[idx] = docToks[i];
        outSegs[idx] = 1;
        outMask[idx] = 1;
        idx++;
    }
    outTokens[idx] = SEP_ID;
    outSegs[idx] = 1;
    outMask[idx] = 1;
}

private ulong verifyKat() {
    // 1. LayerNorm zero-mean, unit-variance check
    float[D_MODEL] vec;
    float[D_MODEL] gamma;
    float[D_MODEL] beta;
    for (uint d = 0; d < D_MODEL; d++) {
        vec[d] = cast(float)d * 0.25f - 4.0f;
        gamma[d] = 1.0f;
        beta[d] = 0.0f;
    }
    layerNormSeqSimd(vec.ptr, gamma.ptr, beta.ptr, 1, D_MODEL);
    float mean = 0.0f;
    float var = 0.0f;
    for (uint d = 0; d < D_MODEL; d++) mean += vec[d];
    mean /= cast(float)D_MODEL;
    for (uint d = 0; d < D_MODEL; d++) {
        float diff = vec[d] - mean;
        var += diff * diff;
    }
    var /= cast(float)D_MODEL;
    if (fabsF(mean) > 1e-4f || fabsF(var - 1.0f) > 1e-3f) {
        return 0xDEAD0001UL;
    }

    // 2. GELU boundary sanity
    float[3] gvals = [0.0f, -8.0f, 8.0f];
    geluInplace(gvals.ptr, 3);
    if (fabsF(gvals[0]) > 1e-6f || fabsF(gvals[1]) > 1e-4f || fabsF(gvals[2] - 8.0f) > 1e-4f) {
        return 0xDEAD0002UL;
    }

    // 3. Softmax probability sum check
    float[8] sm = [1.0f, -2.0f, 3.5f, 0.2f, -1e30f, 0.0f, 2.1f, -0.5f];
    softmaxRow(sm.ptr, 8);
    float smSum = 0.0f;
    for (uint i = 0; i < 8; i++) smSum += sm[i];
    if (fabsF(smSum - 1.0f) > 1e-5f || sm[4] > 1e-7f) {
        return 0xDEAD0003UL;
    }
    return 0;
}

struct ScoredCandidate {
    uint docId;
    float logit;
    float prob;
}

ulong benchmark() {
    ulong err = verifyKat();
    if (err != 0) return err;

    initCrossEncoderModel(&g_model, 0xCE20260001UL);

    ulong h = 14695981039346656037UL;
    ulong rng = 0x9E3779B97F4A7C15UL;

    ushort[14] qToks;
    ushort[30] dToks;
    ushort[SEQ_LEN] pairToks;
    ubyte[SEQ_LEN] segIds;
    ubyte[SEQ_LEN] attnMask;
    ScoredCandidate[12] cands;

    for (uint qIdx = 0; qIdx < 2; qIdx++) {
        uint qLen = 10 + qIdx * 2;
        for (uint i = 0; i < qLen; i++) {
            qToks[i] = cast(ushort)(10 + ((splitmix64(&rng) % 480) & 0xFFFF));
        }

        for (uint dIdx = 0; dIdx < 12; dIdx++) {
            uint dLen = 22 + (dIdx % 8);
            for (uint i = 0; i < dLen; i++) {
                // Inject controlled query-token overlap depending on candidate index
                if (dIdx % 3 == 0 && i < qLen && (i % 2 == 0)) {
                    dToks[i] = qToks[i];
                } else {
                    dToks[i] = cast(ushort)(10 + ((splitmix64(&rng) % 480) & 0xFFFF));
                }
            }

            buildPairSequence(qToks.ptr, qLen, dToks.ptr, dLen, pairToks.ptr, segIds.ptr, attnMask.ptr);
            PairOutput res = scorePair(&g_model, &g_ws, pairToks.ptr, segIds.ptr, attnMask.ptr, SEQ_LEN);

            cands[dIdx].docId = dIdx;
            cands[dIdx].logit = res.logit;
            cands[dIdx].prob = res.prob;

            // Fold [CLS] representation into checksum
            for (uint d = 0; d < D_MODEL; d++) {
                float cv = res.cls_vec[d] * 4096.0f;
                int qv = cast(int)(cv >= 0.0f ? cv + 0.5f : cv - 0.5f);
                h = fnv1a64(h, cast(ulong)cast(long)qv);
            }
        }

        // Sort candidates descending by relevance logit
        for (uint i = 1; i < 12; i++) {
            ScoredCandidate key = cands[i];
            int j = cast(int)i - 1;
            while (j >= 0 && cands[j].logit < key.logit) {
                cands[j + 1] = cands[j];
                j--;
            }
            cands[j + 1] = key;
        }

        for (uint r = 0; r < 12; r++) {
            h = fnv1a64(h, cast(ulong)cands[r].docId);
            float lv = cands[r].logit * 10000.0f;
            float pv = cands[r].prob * 100000.0f;
            int ql = cast(int)(lv >= 0.0f ? lv + 0.5f : lv - 0.5f);
            int qp = cast(int)(pv >= 0.0f ? pv + 0.5f : pv - 0.5f);
            h = fnv1a64(h, cast(ulong)cast(long)ql);
            h = fnv1a64(h, cast(ulong)cast(long)qp);
        }
    }

    return h;
}
