module main;

import alp;

ulong fnv1a64(ulong h, ulong v) @nogc nothrow {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

ulong xorshift64(ulong x) @nogc nothrow {
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    return x;
}

void buildDoubleCorpora(double* buf, uint regime, uint n) @nogc nothrow {
    ulong rng = 0x9E3779B97F4A7C15UL ^ (cast(ulong)regime * 0xBF58476D1CE4E5B9UL);
    if (regime == 0) {
        // IoT temperature & pressure (2 decimal places + -0.0 + NaN exceptions)
        for (uint i = 0; i < n; i++) {
            rng = xorshift64(rng);
            if (i == 137 || i == 771) {
                ulong bits = (i == 137) ? 0x8000000000000000UL : 0x7FF8000000000001UL;
                buf[i] = *cast(double*)&bits;
            } else {
                int ticks = 1850 + cast(int)(rng % 1900UL);
                buf[i] = cast(double)ticks / 100.0;
            }
        }
    } else if (regime == 1) {
        // Financial FX quotes (4 decimals + occasional extreme outlier)
        for (uint i = 0; i < n; i++) {
            rng = xorshift64(rng);
            if ((i & 127) == 41) {
                buf[i] = 1.085 + cast(double)(rng & 0xFFFFUL) * 1.0e-12;
            } else {
                int bps = 10850 + cast(int)(rng & 0x3FFUL) - 512;
                buf[i] = cast(double)bps / 10000.0;
            }
        }
    } else if (regime == 2) {
        // GPS latitude deltas (6 decimal places)
        for (uint i = 0; i < n; i++) {
            rng = xorshift64(rng);
            long micro = 37774900L + (cast(long)(rng & 0xFFFUL) - 2048L);
            buf[i] = cast(double)micro / 1000000.0;
        }
    } else {
        // Trailing-zero power integers (f > 0 factor compression)
        for (uint i = 0; i < n; i++) {
            rng = xorshift64(rng);
            long kw = (420L + cast(long)(rng & 0x7FUL)) * 10000L;
            buf[i] = cast(double)kw;
        }
    }
}

void buildFloatCorpus(float* buf, uint n) @nogc nothrow {
    ulong rng = 0xCAFEBABE12345678UL;
    for (uint i = 0; i < n; i++) {
        rng = xorshift64(rng);
        if (i == 299 || i == 888) {
            uint bits = (i == 299) ? 0x80000000U : 0x7FC00001U;
            buf[i] = *cast(float*)&bits;
        } else {
            int mv = 3300 + cast(int)(rng & 0x1FFUL) - 256;
            buf[i] = cast(float)mv / 1000.0f;
        }
    }
}

extern(C) ulong benchmark() @nogc nothrow {
    glorp_heap_reset();

    double* in64 = cast(double*)glorp_malloc(ALP_VEC_SIZE * double.sizeof);
    double* out64 = cast(double*)glorp_malloc(ALP_VEC_SIZE * double.sizeof);
    ulong h = 14695981039346656037UL;

    for (uint r = 0; r < 4; r++) {
        buildDoubleCorpora(in64, r, cast(uint)ALP_VEC_SIZE);
        AlpEncodedVector64 enc = alpEncodeVector64(in64, cast(uint)ALP_VEC_SIZE);
        alpDecodeVector64Simd(&enc, out64);

        for (uint i = 0; i < ALP_VEC_SIZE; i++) {
            ulong bIn = f64Bits(in64[i]);
            ulong bOut = f64Bits(out64[i]);
            if (bIn != bOut) {
                return 0xDEAD0000UL | (cast(ulong)r << 12) | cast(ulong)i;
            }
            h = fnv1a64(h, bOut);
        }
        h = fnv1a64(h, enc.expIdx);
        h = fnv1a64(h, enc.facIdx);
        h = fnv1a64(h, enc.bitWidth);
        h = fnv1a64(h, enc.excCount);
        h = fnv1a64(h, enc.packedWordCount);
        h = fnv1a64(h, cast(ulong)enc.forBase);
    }

    float* in32 = cast(float*)glorp_malloc(ALP_VEC_SIZE * float.sizeof);
    float* out32 = cast(float*)glorp_malloc(ALP_VEC_SIZE * float.sizeof);
    buildFloatCorpus(in32, cast(uint)ALP_VEC_SIZE);
    AlpEncodedVector32 enc32 = alpEncodeVector32(in32, cast(uint)ALP_VEC_SIZE);
    alpDecodeVector32Simd(&enc32, out32);

    for (uint i = 0; i < ALP_VEC_SIZE; i++) {
        uint bIn = f32Bits(in32[i]);
        uint bOut = f32Bits(out32[i]);
        if (bIn != bOut) {
            return 0xDEAD5000UL | cast(ulong)i;
        }
        h = fnv1a64(h, bOut);
    }
    h = fnv1a64(h, enc32.expIdx);
    h = fnv1a64(h, enc32.bitWidth);
    h = fnv1a64(h, enc32.excCount);
    h = fnv1a64(h, enc32.packedWordCount);

    return h;
}
