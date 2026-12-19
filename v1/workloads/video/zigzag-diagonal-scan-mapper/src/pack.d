module pack;

@nogc nothrow:

struct RunLevelPair {
    ushort run;
    short level;
}

struct ScanPackResult {
    uint numPairs;
    ushort lastSigIdx;
    uint totalNonZero;
    uint totalZeroRuns;
    ulong sigMaskLo;
    ulong sigMaskHi;
}

ScanPackResult scanAndPackBlock(
    const short* block2D,
    const ushort* scanLut,
    uint nCoeffs,
    short* linearOut,
    RunLevelPair* pairsOut
) {
    ScanPackResult res;
    uint run = 0;
    uint pairIdx = 0;
    ushort lastSig = 0;

    for (uint k = 0; k < nCoeffs; k++) {
        short coeff = block2D[scanLut[k]];
        linearOut[k] = coeff;
        if (coeff == 0) {
            run++;
        } else {
            pairsOut[pairIdx++] = RunLevelPair(cast(ushort)run, coeff);
            res.totalZeroRuns += run;
            res.totalNonZero++;
            lastSig = cast(ushort)k;
            if (k < 64) {
                res.sigMaskLo |= (1UL << k);
            } else if (k < 128) {
                res.sigMaskHi |= (1UL << (k - 64));
            }
            run = 0;
        }
    }

    res.numPairs = pairIdx;
    res.lastSigIdx = lastSig;
    return res;
}

void unpackAndInverseScan(
    const RunLevelPair* pairs,
    uint numPairs,
    const ushort* scanLut,
    uint nCoeffs,
    short* blockOut
) {
    for (uint i = 0; i < nCoeffs; i++) {
        blockOut[i] = 0;
    }

    uint k = 0;
    for (uint p = 0; p < numPairs; p++) {
        k += pairs[p].run;
        if (k >= nCoeffs) break;
        blockOut[scanLut[k]] = pairs[p].level;
        k++;
    }
}

// Synthesizes a quantized 2D transform block with realistic frequency decay + directional bias.
void synthQuantizedBlock(
    short* dst,
    uint side,
    uint seed,
    int qpStep,
    uint mode // 0=isotropic, 1=horizontal-detail, 2=vertical-detail
) {
    uint s = seed * 1664525u + 1013904223u;
    for (uint r = 0; r < side; r++) {
        for (uint c = 0; c < side; c++) {
            s = s * 1664525u + 1013904223u;
            uint wr = mode == 1 ? (r * 3) : (mode == 2 ? (r / 2) : r);
            uint wc = mode == 2 ? (c * 3) : (mode == 1 ? (c / 2) : c);
            uint freqDist = wr + wc;

            // High-energy DC and low-frequency region, tapering off diagonally
            int baseAmp = 960 / cast(int)(1 + freqDist * freqDist);
            int noise = cast(int)((s >> 22) & 0x3FFu) - 512;
            int raw = (baseAmp * ((noise & 1) != 0 ? 1 : -1)) + (noise / cast(int)(1 + freqDist));
            if (r == 0 && c == 0) {
                raw = 320 + (cast(int)(s & 0xFFu)); // positive DC
            }

            // Dead-zone uniform scalar quantization
            int absRaw = raw < 0 ? -raw : raw;
            int q = absRaw < qpStep ? 0 : ((absRaw + (qpStep >> 2)) / qpStep);
            if (raw < 0) q = -q;
            if (q > 2047) q = 2047;
            if (q < -2047) q = -2047;
            dst[r * side + c] = cast(short)q;
        }
    }
}
