module gorilla;

@nogc nothrow:

extern (C) void* memset(void* dst, int c, size_t n)
{
    ubyte* p = cast(ubyte*) dst;
    ubyte v = cast(ubyte) c;
    for (size_t i = 0; i < n; i++)
        p[i] = v;
    return dst;
}

extern (C) void* memcpy(void* dst, const(void)* src, size_t n)
{
    ubyte* d = cast(ubyte*) dst;
    const(ubyte)* s = cast(const(ubyte)*) src;
    for (size_t i = 0; i < n; i++)
        d[i] = s[i];
    return dst;
}

union DoubleBits
{
    double d;
    ulong u;
}

ulong doubleToBits(double d)
{
    DoubleBits db = void;
    db.d = d;
    return db.u;
}

double bitsToDouble(ulong u)
{
    DoubleBits db = void;
    db.u = u;
    return db.d;
}

uint clz64(ulong x)
{
    if (x == 0)
        return 64;
    uint n = 0;
    if ((x >> 32) == 0) { n += 32; x <<= 32; }
    if ((x >> 48) == 0) { n += 16; x <<= 16; }
    if ((x >> 56) == 0) { n += 8;  x <<= 8;  }
    if ((x >> 60) == 0) { n += 4;  x <<= 4;  }
    if ((x >> 62) == 0) { n += 2;  x <<= 2;  }
    if ((x >> 63) == 0) { n += 1; }
    return n;
}

uint ctz64(ulong x)
{
    if (x == 0)
        return 64;
    uint n = 0;
    if ((x & 0x0000_0000_ffff_ffffUL) == 0) { n += 32; x >>= 32; }
    if ((x & 0x0000_0000_0000_ffffUL) == 0) { n += 16; x >>= 16; }
    if ((x & 0x0000_0000_0000_00ffUL) == 0) { n += 8;  x >>= 8;  }
    if ((x & 0x0000_0000_0000_000fUL) == 0) { n += 4;  x >>= 4;  }
    if ((x & 0x0000_0000_0000_0003UL) == 0) { n += 2;  x >>= 2;  }
    if ((x & 0x0000_0000_0000_0001UL) == 0) { n += 1; }
    return n;
}

struct BitWriter
{
@nogc nothrow:
    ubyte* buf;
    size_t cap;
    size_t bytePos;
    ubyte curByte;
    uint bitIdx; // 0..7 bits filled in curByte (MSB-first)
    size_t totalBits;

    void init(ubyte* b, size_t c)
    {
        buf = b;
        cap = c;
        bytePos = 0;
        curByte = 0;
        bitIdx = 0;
        totalBits = 0;
    }

    bool writeBits(ulong val, uint nbits)
    {
        if (nbits == 0)
            return true;
        for (int i = cast(int) nbits - 1; i >= 0; i--)
        {
            uint bit = cast(uint)((val >> i) & 1UL);
            curByte = cast(ubyte)((curByte << 1) | bit);
            bitIdx++;
            totalBits++;
            if (bitIdx == 8)
            {
                if (bytePos >= cap)
                    return false;
                buf[bytePos++] = curByte;
                curByte = 0;
                bitIdx = 0;
            }
        }
        return true;
    }

    bool flush()
    {
        if (bitIdx > 0)
        {
            if (bytePos >= cap)
                return false;
            buf[bytePos++] = cast(ubyte)(curByte << (8 - bitIdx));
            curByte = 0;
            bitIdx = 0;
        }
        return true;
    }
}

struct BitReader
{
@nogc nothrow:
    const(ubyte)* buf;
    size_t totalBits;
    size_t bitPos;

    void init(const(ubyte)* b, size_t bits)
    {
        buf = b;
        totalBits = bits;
        bitPos = 0;
    }

    bool readBit(uint* outBit)
    {
        if (bitPos >= totalBits)
            return false;
        size_t bIdx = bitPos >> 3;
        uint shift = 7 - cast(uint)(bitPos & 7);
        *outBit = (buf[bIdx] >> shift) & 1;
        bitPos++;
        return true;
    }

    bool readBits(uint nbits, ulong* outVal)
    {
        if (bitPos + nbits > totalBits)
            return false;
        ulong acc = 0;
        for (uint i = 0; i < nbits; i++)
        {
            uint b = 0;
            if (!readBit(&b))
                return false;
            acc = (acc << 1) | b;
        }
        *outVal = acc;
        return true;
    }
}

struct GorillaStats
{
    ulong points;
    ulong zeroXor;
    ulong reusedWindow;
    ulong newWindow;
    ulong[5] dodBuckets;
}

struct GorillaEncoder
{
@nogc nothrow:
    BitWriter bw;
    ulong count;
    ulong prevTs;
    long prevDelta;
    ulong prevValBits;
    uint prevLeading;
    uint prevTrailing;
    GorillaStats stats;

    void init(ubyte* outBuf, size_t cap)
    {
        bw.init(outBuf, cap);
        count = 0;
        prevTs = 0;
        prevDelta = 0;
        prevValBits = 0;
        prevLeading = 0xff;
        prevTrailing = 0;
        stats = GorillaStats.init;
    }

    bool encodePoint(ulong ts, double value)
    {
        ulong valBits = doubleToBits(value);
        stats.points++;

        if (count == 0)
        {
            // First point: full 64-bit timestamp + full 64-bit IEEE-754 value
            if (!bw.writeBits(ts, 64))
                return false;
            if (!bw.writeBits(valBits, 64))
                return false;
            prevTs = ts;
            prevValBits = valBits;
            count = 1;
            return true;
        }

        if (count == 1)
        {
            long delta = cast(long)(ts - prevTs);
            // Encode first delta in 14 bits when in [0, 16383], else fallback marker 0x3fff + 32-bit
            if (delta >= 0 && delta < 16383)
            {
                if (!bw.writeBits(cast(ulong) delta, 14))
                    return false;
            }
            else
            {
                if (!bw.writeBits(0x3fffUL, 14))
                    return false;
                if (!bw.writeBits(cast(ulong) cast(uint) delta, 32))
                    return false;
            }
            prevDelta = delta;
            prevTs = ts;
        }
        else
        {
            long delta = cast(long)(ts - prevTs);
            long dod = delta - prevDelta;
            if (dod == 0)
            {
                stats.dodBuckets[0]++;
                if (!bw.writeBits(0, 1))
                    return false;
            }
            else if (dod >= -63 && dod <= 64)
            {
                stats.dodBuckets[1]++;
                if (!bw.writeBits(0b10, 2))
                    return false;
                if (!bw.writeBits(cast(ulong)(dod + 63), 7))
                    return false;
            }
            else if (dod >= -255 && dod <= 256)
            {
                stats.dodBuckets[2]++;
                if (!bw.writeBits(0b110, 3))
                    return false;
                if (!bw.writeBits(cast(ulong)(dod + 255), 9))
                    return false;
            }
            else if (dod >= -2047 && dod <= 2048)
            {
                stats.dodBuckets[3]++;
                if (!bw.writeBits(0b1110, 4))
                    return false;
                if (!bw.writeBits(cast(ulong)(dod + 2047), 12))
                    return false;
            }
            else
            {
                stats.dodBuckets[4]++;
                if (!bw.writeBits(0b1111, 4))
                    return false;
                if (!bw.writeBits(cast(ulong) cast(uint) cast(int) dod, 32))
                    return false;
            }
            prevDelta = delta;
            prevTs = ts;
        }

        // Value XOR compression
        ulong xorVal = valBits ^ prevValBits;
        if (xorVal == 0)
        {
            stats.zeroXor++;
            if (!bw.writeBits(0, 1))
                return false;
        }
        else
        {
            if (!bw.writeBits(1, 1))
                return false;
            uint leading = clz64(xorVal);
            if (leading > 31)
                leading = 31; // 5-bit Gorilla field limit
            uint trailing = ctz64(xorVal);

            if (prevLeading != 0xff && leading >= prevLeading && trailing >= prevTrailing)
            {
                stats.reusedWindow++;
                if (!bw.writeBits(0, 1))
                    return false;
                uint mlen = 64 - prevLeading - prevTrailing;
                if (!bw.writeBits(xorVal >> prevTrailing, mlen))
                    return false;
            }
            else
            {
                stats.newWindow++;
                if (!bw.writeBits(1, 1))
                    return false;
                uint mlen = 64 - leading - trailing;
                if (!bw.writeBits(leading, 5))
                    return false;
                if (!bw.writeBits(mlen - 1, 6))
                    return false;
                if (!bw.writeBits(xorVal >> trailing, mlen))
                    return false;
                prevLeading = leading;
                prevTrailing = trailing;
            }
        }

        prevValBits = valBits;
        count++;
        return true;
    }

    size_t finish()
    {
        size_t bits = bw.totalBits;
        if (!bw.flush())
            return 0;
        return bits;
    }
}

struct GorillaDecoder
{
@nogc nothrow:
    BitReader br;
    ulong expectedCount;
    ulong idx;
    ulong prevTs;
    long prevDelta;
    ulong prevValBits;
    uint prevLeading;
    uint prevTrailing;

    void init(const(ubyte)* buf, size_t totalBits, ulong count)
    {
        br.init(buf, totalBits);
        expectedCount = count;
        idx = 0;
        prevTs = 0;
        prevDelta = 0;
        prevValBits = 0;
        prevLeading = 0;
        prevTrailing = 0;
    }

    bool decodePoint(ulong* outTs, double* outVal)
    {
        if (idx >= expectedCount)
            return false;

        if (idx == 0)
        {
            ulong ts = 0;
            ulong vb = 0;
            if (!br.readBits(64, &ts) || !br.readBits(64, &vb))
                return false;
            prevTs = ts;
            prevValBits = vb;
            idx = 1;
            *outTs = ts;
            *outVal = bitsToDouble(vb);
            return true;
        }

        long delta = 0;
        if (idx == 1)
        {
            ulong d = 0;
            if (!br.readBits(14, &d))
                return false;
            if (d == 0x3fffUL)
            {
                ulong d32 = 0;
                if (!br.readBits(32, &d32))
                    return false;
                delta = cast(long) cast(int) cast(uint) d32;
            }
            else
            {
                delta = cast(long) d;
            }
        }
        else
        {
            uint b0 = 0;
            if (!br.readBit(&b0))
                return false;
            long dod = 0;
            if (b0 == 0)
            {
                dod = 0;
            }
            else
            {
                uint b1 = 0;
                if (!br.readBit(&b1))
                    return false;
                if (b1 == 0)
                {
                    ulong v = 0;
                    if (!br.readBits(7, &v))
                        return false;
                    dod = cast(long) v - 63;
                }
                else
                {
                    uint b2 = 0;
                    if (!br.readBit(&b2))
                        return false;
                    if (b2 == 0)
                    {
                        ulong v = 0;
                        if (!br.readBits(9, &v))
                            return false;
                        dod = cast(long) v - 255;
                    }
                    else
                    {
                        uint b3 = 0;
                        if (!br.readBit(&b3))
                            return false;
                        if (b3 == 0)
                        {
                            ulong v = 0;
                            if (!br.readBits(12, &v))
                                return false;
                            dod = cast(long) v - 2047;
                        }
                        else
                        {
                            ulong v = 0;
                            if (!br.readBits(32, &v))
                                return false;
                            dod = cast(long) cast(int) cast(uint) v;
                        }
                    }
                }
            }
            delta = prevDelta + dod;
        }
        prevDelta = delta;
        prevTs = prevTs + cast(ulong) delta;

        // Decode value XOR
        uint nonZero = 0;
        if (!br.readBit(&nonZero))
            return false;
        ulong valBits = prevValBits;
        if (nonZero != 0)
        {
            uint newWin = 0;
            if (!br.readBit(&newWin))
                return false;
            if (newWin != 0)
            {
                ulong lead = 0;
                ulong mlenMinus1 = 0;
                if (!br.readBits(5, &lead) || !br.readBits(6, &mlenMinus1))
                    return false;
                prevLeading = cast(uint) lead;
                uint mlen = cast(uint) mlenMinus1 + 1;
                if (prevLeading + mlen > 64)
                    return false;
                prevTrailing = 64 - prevLeading - mlen;
            }
            uint mlen = 64 - prevLeading - prevTrailing;
            ulong sig = 0;
            if (!br.readBits(mlen, &sig))
                return false;
            valBits = prevValBits ^ (sig << prevTrailing);
        }

        prevValBits = valBits;
        idx++;
        *outTs = prevTs;
        *outVal = bitsToDouble(valBits);
        return true;
    }
}
