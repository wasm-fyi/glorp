module main;

import packbits;

@nogc nothrow:

private enum size_t BLOCK_CAP = 8192;
private enum size_t COMP_CAP = BLOCK_CAP + (BLOCK_CAP / 128) + 64;
private enum uint NUM_BLOCKS = 5;

private __gshared ubyte[BLOCK_CAP] gInput;
private __gshared ubyte[COMP_CAP] gComp;
private __gshared ubyte[BLOCK_CAP] gDecomp;

private uint xorshift32(ref uint state) pure {
    uint x = state;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    state = x;
    return x;
}

private size_t generateScanline(ubyte* buf, size_t cap, uint profile) {
    uint rng = 0x5A17_31E9u * (profile + 1u);
    size_t pos = 0;

    if (profile == 0) {
        // TIFF fax/monochrome scanline: alternating white/black long runs + short edge transitions
        uint toggle = 0;
        while (pos < cap) {
            uint run = 12u + (xorshift32(rng) & 127u);
            ubyte val = (toggle & 1u) == 0u ? 0xFF : 0x00;
            for (uint k = 0; k < run && pos < cap; ++k) buf[pos++] = val;
            if (pos < cap) buf[pos++] = cast(ubyte)(0xAA ^ (toggle & 0x0F));
            ++toggle;
        }
    } else if (profile == 1) {
        // High-entropy noise interleaved with 2-byte and 3-byte repeats (tests lookahead threshold!)
        while (pos < cap) {
            uint r = xorshift32(rng);
            if ((r & 7u) < 5u) {
                buf[pos++] = cast(ubyte)(r >> 8);
            } else {
                uint rlen = 2u + ((r >> 4) & 3u);
                ubyte sym = cast(ubyte)(r >> 16);
                for (uint k = 0; k < rlen && pos < cap; ++k) buf[pos++] = sym;
            }
        }
    } else if (profile == 2) {
        // >128-byte runs & >128-byte literal stretches (exercises 128-byte chunk splitting)
        for (size_t i = 0; i < cap; ++i) {
            if ((i & 511) < 300) {
                buf[i] = 0x42;
            } else {
                buf[i] = cast(ubyte)((i * 73 + (i >> 3)) & 0xFF);
            }
        }
        pos = cap;
    } else if (profile == 3) {
        // 8-bit grayscale gradient plateaus
        while (pos < cap) {
            ubyte level = cast(ubyte)((pos >> 5) & 0xFF);
            uint span = 1u + (xorshift32(rng) & 15u);
            for (uint k = 0; k < span && pos < cap; ++k) buf[pos++] = level;
        }
    } else {
        // Mixed short 2-byte pairs and 4-byte runs
        while (pos < cap) {
            ubyte a = cast(ubyte)(xorshift32(rng) & 0x1F);
            buf[pos++] = a;
            if (pos < cap) buf[pos++] = a;
            if ((xorshift32(rng) & 3u) == 0u && pos + 2 <= cap) {
                buf[pos++] = a;
                buf[pos++] = a;
            }
        }
    }
    return pos;
}

private uint crc32Update(uint crc, const(ubyte)* data, size_t len) pure {
    uint c = ~crc;
    for (size_t i = 0; i < len; ++i) {
        c ^= cast(uint)data[i];
        for (int b = 0; b < 8; ++b) {
            uint mask = 0u - (c & 1u);
            c = (c >> 1) ^ (0xEDB88320u & mask);
        }
    }
    return ~c;
}

private ulong fnv1aUpdate(ulong h, const(ubyte)* data, size_t len) pure {
    for (size_t i = 0; i < len; ++i) {
        h ^= cast(ulong)data[i];
        h *= 1099511628211UL;
    }
    return h;
}

extern(C) ulong benchmark() {
    uint compCrc = 0;
    uint decompCrc = 0;
    ulong compFnv = 14695981039346656037UL;
    ulong decompFnv = 14695981039346656037UL;
    ulong totalIn = 0;
    ulong totalComp = 0;

    for (uint p = 0; p < NUM_BLOCKS; ++p) {
        size_t cap = 4096 + p * 1024;
        size_t inLen = generateScanline(gInput.ptr, cap, p);

        size_t compLen = 0;
        if (packbitsEncode(gInput.ptr, inLen, gComp.ptr, COMP_CAP, compLen) != 0) {
            return 0xDEAD000100000000UL | p;
        }

        for (size_t i = 0; i < inLen; ++i) gDecomp[i] = 0x5A;

        size_t decLen = 0;
        if (packbitsDecode(gComp.ptr, compLen, gDecomp.ptr, BLOCK_CAP, decLen) != 0) {
            return 0xDEAD000200000000UL | p;
        }
        if (decLen != inLen) {
            return 0xDEAD000300000000UL | cast(ulong)decLen;
        }

        for (size_t i = 0; i < inLen; ++i) {
            if (gDecomp[i] != gInput[i]) {
                return 0xDEAD000400000000UL | (cast(ulong)p << 16) | cast(ulong)i;
            }
        }

        compCrc = crc32Update(compCrc, gComp.ptr, compLen);
        decompCrc = crc32Update(decompCrc, gDecomp.ptr, inLen);
        compFnv = fnv1aUpdate(compFnv, gComp.ptr, compLen);
        decompFnv = fnv1aUpdate(decompFnv, gDecomp.ptr, inLen);
        totalIn += inLen;
        totalComp += compLen;
    }

    // Verify NOP (0x80) handling and strict buffer-bound rejection
    static immutable ubyte[5] nopStream = [0x80, 0x01, 0x41, 0x42, 0x80];
    ubyte[4] tinyOut = void;
    size_t tinyLen = 0;
    if (packbitsDecode(nopStream.ptr, nopStream.length, tinyOut.ptr, tinyOut.length, tinyLen) != 0 ||
        tinyLen != 2 || tinyOut[0] != 0x41 || tinyOut[1] != 0x42) {
        return 0xDEAD000500000000UL;
    }
    static immutable ubyte[2] badTrunc = [0x03, 0x41]; // claims 4 literal bytes, only 1 follows
    if (packbitsDecode(badTrunc.ptr, badTrunc.length, tinyOut.ptr, tinyOut.length, tinyLen) == 0) {
        return 0xDEAD000600000000UL;
    }
    static immutable ubyte[2] badOverflow = [0xFA, 0x55]; // -6 => 7 repeats into 4-byte output buffer
    if (packbitsDecode(badOverflow.ptr, badOverflow.length, tinyOut.ptr, tinyOut.length, tinyLen) == 0) {
        return 0xDEAD000700000000UL;
    }

    ulong digest = compFnv ^ ((decompFnv << 11) | (decompFnv >> 53));
    digest ^= (cast(ulong)compCrc << 32) | cast(ulong)decompCrc;
    digest ^= (totalComp << 19) ^ totalIn;
    return digest;
}
