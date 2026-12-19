module alp;

import core.simd;
import ldc.intrinsics;

extern(C) @nogc nothrow {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void* glorp_calloc(size_t nmemb, size_t size);
    void glorp_free(void* ptr);
    void* memcpy(void* dst, const(void)* src, size_t n);
    void* memset(void* dst, int c, size_t n);
}

enum size_t ALP_VEC_SIZE = 1024;
enum size_t ALP_SAMPLES  = 32;
enum ubyte  MAX_EXP      = 16;

// Exact powers of 10 and inverse powers of 10 up to 10^16
__gshared immutable double[19] FACT_ARR = [
    1.0,
    10.0,
    100.0,
    1000.0,
    10000.0,
    100000.0,
    1000000.0,
    10000000.0,
    100000000.0,
    1000000000.0,
    10000000000.0,
    100000000000.0,
    1000000000000.0,
    10000000000000.0,
    100000000000000.0,
    1000000000000000.0,
    10000000000000000.0,
    100000000000000000.0,
    1000000000000000000.0
];

__gshared immutable double[19] FRAC_ARR = [
    1.0,
    0.1,
    0.01,
    0.001,
    0.0001,
    0.00001,
    0.000001,
    0.0000001,
    0.00000001,
    0.000000001,
    0.0000000001,
    0.00000000001,
    0.000000000001,
    0.0000000000001,
    0.00000000000001,
    0.000000000000001,
    0.0000000000000001,
    0.00000000000000001,
    0.000000000000000001
];

// Sweet constant 2^51 + 2^52 for branchless IEEE-754 round-to-nearest-even
enum double SWEET_F64 = 6755399441055744.0;
enum double MAX_ENCODABLE_F64 = 2251799813685248.0; // 2^51

pragma(inline, true)
ulong f64Bits(double d) @nogc nothrow {
    return *cast(const(ulong)*)&d;
}

pragma(inline, true)
uint f32Bits(float f) @nogc nothrow {
    return *cast(const(uint)*)&f;
}

pragma(inline, true)
long fastRoundF64(double x) @nogc nothrow {
    double r = (x + SWEET_F64) - SWEET_F64;
    return cast(long)r;
}

pragma(inline, true)
double alpEncodeDecodeCheck(double val, ubyte expIdx, ubyte facIdx, out long encodedOut, out bool exactOut) @nogc nothrow {
    double scaled = val * FACT_ARR[expIdx] * FRAC_ARR[facIdx];
    if (!(scaled >= -MAX_ENCODABLE_F64 && scaled <= MAX_ENCODABLE_F64)) {
        encodedOut = 0;
        exactOut = false;
        return 0.0;
    }
    long enc = fastRoundF64(scaled);
    double dec = (cast(double)enc) * FACT_ARR[facIdx] * FRAC_ARR[expIdx];
    encodedOut = enc;
    exactOut = (f64Bits(dec) == f64Bits(val));
    return dec;
}

struct AlpEncodedVector64 {
    uint count;
    ubyte expIdx;
    ubyte facIdx;
    ubyte bitWidth;
    long forBase;
    uint packedWordCount;
    ulong* packedWords;
    uint excCount;
    ushort* excPositions;
    double* excValues;
}

ubyte bitWidthU64(ulong v) @nogc nothrow {
    if (v == 0) return 0;
    return cast(ubyte)(64 - cast(uint)llvm_ctlz(v, false));
}

void bitPack64(const(ulong)* src, uint count, ubyte bw, ulong* dst, out uint wordCount) @nogc nothrow {
    if (bw == 0) {
        wordCount = 0;
        return;
    }
    size_t bitPos = 0;
    size_t totalBits = cast(size_t)count * cast(size_t)bw;
    size_t words = (totalBits + 63) / 64;
    memset(dst, 0, words * ulong.sizeof);
    ulong mask = (bw == 64) ? ~0UL : ((1UL << bw) - 1UL);
    for (uint i = 0; i < count; i++) {
        ulong val = src[i] & mask;
        size_t wIdx = bitPos >> 6;
        uint shift = cast(uint)(bitPos & 63);
        dst[wIdx] |= val << shift;
        if (shift + bw > 64) {
            dst[wIdx + 1] |= val >> (64 - shift);
        }
        bitPos += bw;
    }
    wordCount = cast(uint)words;
}

void bitUnpack64(const(ulong)* src, uint count, ubyte bw, ulong* dst) @nogc nothrow {
    if (bw == 0) {
        memset(dst, 0, count * ulong.sizeof);
        return;
    }
    ulong mask = (bw == 64) ? ~0UL : ((1UL << bw) - 1UL);
    size_t bitPos = 0;
    for (uint i = 0; i < count; i++) {
        size_t wIdx = bitPos >> 6;
        uint shift = cast(uint)(bitPos & 63);
        ulong v = src[wIdx] >> shift;
        if (shift + bw > 64) {
            v |= src[wIdx + 1] << (64 - shift);
        }
        dst[i] = v & mask;
        bitPos += bw;
    }
}

void chooseBestCombination64(const(double)* data, uint count, out ubyte bestExp, out ubyte bestFac) @nogc nothrow {
    double[ALP_SAMPLES] samples;
    uint stride = count / ALP_SAMPLES;
    if (stride == 0) stride = 1;
    uint nSamp = 0;
    for (uint i = 0; i < count && nSamp < ALP_SAMPLES; i += stride) {
        samples[nSamp++] = data[i];
    }

    ulong bestCost = ulong.max;
    bestExp = 0;
    bestFac = 0;

    for (ubyte e = 0; e <= MAX_EXP; e++) {
        for (ubyte f = 0; f <= e; f++) {
            long minVal = long.max;
            long maxVal = long.min;
            uint exc = 0;
            uint valid = 0;
            for (uint s = 0; s < nSamp; s++) {
                long enc;
                bool ok;
                alpEncodeDecodeCheck(samples[s], e, f, enc, ok);
                if (ok) {
                    if (enc < minVal) minVal = enc;
                    if (enc > maxVal) maxVal = enc;
                    valid++;
                } else {
                    exc++;
                }
            }
            ubyte bw = 64;
            if (valid > 0) {
                ulong span = cast(ulong)maxVal - cast(ulong)minVal;
                bw = bitWidthU64(span);
            }
            // Prefer smaller e/f on tie (lower rounding drift)
            ulong estCost = cast(ulong)nSamp * cast(ulong)bw + cast(ulong)exc * 80UL;
            if (estCost < bestCost) {
                bestCost = estCost;
                bestExp = e;
                bestFac = f;
            }
        }
    }
}

AlpEncodedVector64 alpEncodeVector64(const(double)* data, uint count) @nogc nothrow {
    AlpEncodedVector64 vec;
    vec.count = count;
    chooseBestCombination64(data, count, vec.expIdx, vec.facIdx);

    long* encoded = cast(long*)glorp_malloc(count * long.sizeof);
    ushort* excPos = cast(ushort*)glorp_malloc(count * ushort.sizeof);
    double* excVal = cast(double*)glorp_malloc(count * double.sizeof);
    uint excCount = 0;

    long minEnc = long.max;
    long maxEnc = long.min;
    long firstGood = 0;
    bool hasGood = false;

    for (uint i = 0; i < count; i++) {
        long enc;
        bool ok;
        alpEncodeDecodeCheck(data[i], vec.expIdx, vec.facIdx, enc, ok);
        if (ok) {
            encoded[i] = enc;
            if (!hasGood) {
                firstGood = enc;
                hasGood = true;
            }
            if (enc < minEnc) minEnc = enc;
            if (enc > maxEnc) maxEnc = enc;
        } else {
            encoded[i] = 0;
            excPos[excCount] = cast(ushort)i;
            excVal[excCount] = data[i];
            excCount++;
        }
    }

    if (!hasGood) {
        minEnc = 0;
        maxEnc = 0;
    } else if (excCount > 0) {
        // Fill exception slots with firstGood so FOR span does not inflate bitwidth
        for (uint k = 0; k < excCount; k++) {
            encoded[excPos[k]] = firstGood;
        }
    }

    vec.forBase = minEnc;
    ulong span = cast(ulong)maxEnc - cast(ulong)minEnc;
    vec.bitWidth = bitWidthU64(span);

    ulong* deltas = cast(ulong*)glorp_malloc(count * ulong.sizeof);
    for (uint i = 0; i < count; i++) {
        deltas[i] = cast(ulong)encoded[i] - cast(ulong)minEnc;
    }

    size_t maxWords = (cast(size_t)count * 64 + 63) / 64 + 2;
    vec.packedWords = cast(ulong*)glorp_malloc(maxWords * ulong.sizeof);
    bitPack64(deltas, count, vec.bitWidth, vec.packedWords, vec.packedWordCount);

    vec.excCount = excCount;
    vec.excPositions = excPos;
    vec.excValues = excVal;
    return vec;
}

pragma(inline, false)
void alpDecodeVector64Simd(const(AlpEncodedVector64)* vec, double* outBuf) @nogc nothrow {
    uint n = vec.count;
    ulong* deltas = cast(ulong*)glorp_malloc(n * ulong.sizeof);
    bitUnpack64(vec.packedWords, n, vec.bitWidth, deltas);

    long2 vBase = void;
    vBase[0] = vec.forBase;
    vBase[1] = vec.forBase;
    double2 vFact = void;
    vFact[0] = FACT_ARR[vec.facIdx];
    vFact[1] = FACT_ARR[vec.facIdx];
    double2 vFrac = void;
    vFrac[0] = FRAC_ARR[vec.expIdx];
    vFrac[1] = FRAC_ARR[vec.expIdx];

    uint i = 0;
    for (; i + 2 <= n; i += 2) {
        long2 vDelta = *cast(const(long2)*)(deltas + i);
        long2 vEnc = vDelta + vBase;
        double2 vF = void;
        vF[0] = cast(double)vEnc[0];
        vF[1] = cast(double)vEnc[1];
        double2 vDec = (vF * vFact) * vFrac;
        *cast(double2*)(outBuf + i) = vDec;
    }
    for (; i < n; i++) {
        long enc = cast(long)(deltas[i] + cast(ulong)vec.forBase);
        outBuf[i] = (cast(double)enc) * FACT_ARR[vec.facIdx] * FRAC_ARR[vec.expIdx];
    }

    for (uint k = 0; k < vec.excCount; k++) {
        outBuf[vec.excPositions[k]] = vec.excValues[k];
    }
}

// 32-bit Float ALP codec using 4-wide SIMD128 (i32x4 + f32x4)
struct AlpEncodedVector32 {
    uint count;
    ubyte expIdx;
    ubyte facIdx;
    ubyte bitWidth;
    int forBase;
    uint packedWordCount;
    uint* packedWords;
    uint excCount;
    ushort* excPositions;
    float* excValues;
}

enum float[10] FACT32 = [1.0f, 10.0f, 100.0f, 1000.0f, 10000.0f, 100000.0f, 1000000.0f, 10000000.0f, 100000000.0f, 1000000000.0f];
enum float[10] FRAC32 = [1.0f, 0.1f, 0.01f, 0.001f, 0.0001f, 0.00001f, 0.000001f, 0.0000001f, 0.00000001f, 0.000000001f];
enum float SWEET_F32 = 12582912.0f; // 2^22 + 2^23

AlpEncodedVector32 alpEncodeVector32(const(float)* data, uint count) @nogc nothrow {
    AlpEncodedVector32 vec;
    vec.count = count;

    // Sample 32 values to select best (e, f)
    ulong bestCost = ulong.max;
    ubyte bestE = 0, bestF = 0;
    uint stride = count / ALP_SAMPLES;
    if (stride == 0) stride = 1;

    for (ubyte e = 0; e <= 8; e++) {
        for (ubyte f = 0; f <= e; f++) {
            int minV = int.max, maxV = int.min;
            uint exc = 0, valid = 0;
            for (uint s = 0; s < count; s += stride) {
                float scaled = data[s] * FACT32[e] * FRAC32[f];
                if (scaled >= -4194304.0f && scaled <= 4194304.0f) {
                    int enc = cast(int)((scaled + SWEET_F32) - SWEET_F32);
                    float dec = cast(float)enc * FACT32[f] * FRAC32[e];
                    if (f32Bits(dec) == f32Bits(data[s])) {
                        if (enc < minV) minV = enc;
                        if (enc > maxV) maxV = enc;
                        valid++;
                        continue;
                    }
                }
                exc++;
            }
            ubyte bw = 32;
            if (valid > 0) {
                uint span = cast(uint)maxV - cast(uint)minV;
                bw = span == 0 ? 0 : cast(ubyte)(32 - cast(uint)llvm_ctlz(span, false));
            }
            ulong cost = cast(ulong)ALP_SAMPLES * bw + cast(ulong)exc * 48UL;
            if (cost < bestCost) {
                bestCost = cost;
                bestE = e;
                bestF = f;
            }
        }
    }

    vec.expIdx = bestE;
    vec.facIdx = bestF;

    int* encoded = cast(int*)glorp_malloc(count * int.sizeof);
    ushort* excPos = cast(ushort*)glorp_malloc(count * ushort.sizeof);
    float* excVal = cast(float*)glorp_malloc(count * float.sizeof);
    uint excCount = 0;
    int minEnc = int.max, maxEnc = int.min, firstGood = 0;
    bool hasGood = false;

    for (uint i = 0; i < count; i++) {
        float scaled = data[i] * FACT32[bestE] * FRAC32[bestF];
        bool ok = false;
        int enc = 0;
        if (scaled >= -4194304.0f && scaled <= 4194304.0f) {
            enc = cast(int)((scaled + SWEET_F32) - SWEET_F32);
            float dec = cast(float)enc * FACT32[bestF] * FRAC32[bestE];
            ok = (f32Bits(dec) == f32Bits(data[i]));
        }
        if (ok) {
            encoded[i] = enc;
            if (!hasGood) { firstGood = enc; hasGood = true; }
            if (enc < minEnc) minEnc = enc;
            if (enc > maxEnc) maxEnc = enc;
        } else {
            encoded[i] = 0;
            excPos[excCount] = cast(ushort)i;
            excVal[excCount] = data[i];
            excCount++;
        }
    }
    if (!hasGood) { minEnc = 0; maxEnc = 0; }
    else if (excCount > 0) {
        for (uint k = 0; k < excCount; k++) encoded[excPos[k]] = firstGood;
    }

    vec.forBase = minEnc;
    uint span = cast(uint)maxEnc - cast(uint)minEnc;
    ubyte bw = span == 0 ? 0 : cast(ubyte)(32 - cast(uint)llvm_ctlz(span, false));
    vec.bitWidth = bw;

    size_t words = (cast(size_t)count * bw + 31) / 32 + 2;
    vec.packedWords = cast(uint*)glorp_calloc(words, uint.sizeof);
    uint mask = (bw == 32) ? ~0U : ((1U << bw) - 1U);
    size_t bitPos = 0;
    if (bw > 0) {
        for (uint i = 0; i < count; i++) {
            uint d = (cast(uint)encoded[i] - cast(uint)minEnc) & mask;
            size_t wIdx = bitPos >> 5;
            uint sh = cast(uint)(bitPos & 31);
            vec.packedWords[wIdx] |= d << sh;
            if (sh + bw > 32) vec.packedWords[wIdx + 1] |= d >> (32 - sh);
            bitPos += bw;
        }
        vec.packedWordCount = cast(uint)((bitPos + 31) / 32);
    } else {
        vec.packedWordCount = 0;
    }
    vec.excCount = excCount;
    vec.excPositions = excPos;
    vec.excValues = excVal;
    return vec;
}

pragma(inline, false)
void alpDecodeVector32Simd(const(AlpEncodedVector32)* vec, float* outBuf) @nogc nothrow {
    uint n = vec.count;
    uint* deltas = cast(uint*)glorp_calloc(n + 4, uint.sizeof);
    ubyte bw = vec.bitWidth;
    if (bw > 0) {
        uint mask = (bw == 32) ? ~0U : ((1U << bw) - 1U);
        size_t bitPos = 0;
        for (uint i = 0; i < n; i++) {
            size_t wIdx = bitPos >> 5;
            uint sh = cast(uint)(bitPos & 31);
            uint v = vec.packedWords[wIdx] >> sh;
            if (sh + bw > 32) v |= vec.packedWords[wIdx + 1] << (32 - sh);
            deltas[i] = v & mask;
            bitPos += bw;
        }
    }

    int4 vBase = void;
    vBase[0] = vec.forBase;
    vBase[1] = vec.forBase;
    vBase[2] = vec.forBase;
    vBase[3] = vec.forBase;
    float4 vFact = void;
    vFact[0] = FACT32[vec.facIdx];
    vFact[1] = FACT32[vec.facIdx];
    vFact[2] = FACT32[vec.facIdx];
    vFact[3] = FACT32[vec.facIdx];
    float4 vFrac = void;
    vFrac[0] = FRAC32[vec.expIdx];
    vFrac[1] = FRAC32[vec.expIdx];
    vFrac[2] = FRAC32[vec.expIdx];
    vFrac[3] = FRAC32[vec.expIdx];

    uint i = 0;
    for (; i + 4 <= n; i += 4) {
        int4 vDelta = *cast(const(int4)*)(deltas + i);
        int4 vEnc = vDelta + vBase;
        float4 vF = void;
        vF[0] = cast(float)vEnc[0];
        vF[1] = cast(float)vEnc[1];
        vF[2] = cast(float)vEnc[2];
        vF[3] = cast(float)vEnc[3];
        float4 vDec = (vF * vFact) * vFrac;
        *cast(float4*)(outBuf + i) = vDec;
    }
    for (; i < n; i++) {
        int enc = cast(int)(deltas[i] + cast(uint)vec.forBase);
        outBuf[i] = cast(float)enc * FACT32[vec.facIdx] * FRAC32[vec.expIdx];
    }
    for (uint k = 0; k < vec.excCount; k++) {
        outBuf[vec.excPositions[k]] = vec.excValues[k];
    }
}
