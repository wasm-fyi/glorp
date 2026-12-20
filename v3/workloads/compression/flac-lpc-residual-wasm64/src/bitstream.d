module bitstream;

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

uint zigzagEncode(int v)
{
    if (v >= 0)
        return cast(uint) v << 1;
    return (cast(uint)(-(v + 1)) << 1) + 1;
}

int zigzagDecode(uint u)
{
    if ((u & 1) == 0)
        return cast(int)(u >> 1);
    return -cast(int)(u >> 1) - 1;
}

ubyte crc8Update(ubyte crc, const(ubyte)* data, size_t len)
{
    ubyte c = crc;
    for (size_t i = 0; i < len; i++)
    {
        c ^= data[i];
        for (int b = 0; b < 8; b++)
        {
            if ((c & 0x80) != 0)
                c = cast(ubyte)((c << 1) ^ 0x07);
            else
                c <<= 1;
        }
    }
    return c;
}

ushort crc16Update(ushort crc, const(ubyte)* data, size_t len)
{
    ushort c = crc;
    for (size_t i = 0; i < len; i++)
    {
        c ^= cast(ushort)(cast(ushort) data[i] << 8);
        for (int b = 0; b < 8; b++)
        {
            if ((c & 0x8000) != 0)
                c = cast(ushort)((c << 1) ^ 0x8005);
            else
                c <<= 1;
        }
    }
    return c;
}

struct BitWriter
{
@nogc nothrow:
    ubyte* buf;
    size_t cap;
    size_t bytePos;
    ubyte curByte;
    uint bitIdx;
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

    bool writeBit(uint bit)
    {
        curByte = cast(ubyte)((curByte << 1) | (bit & 1));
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
        return true;
    }

    bool writeBits(ulong val, uint nbits)
    {
        if (nbits == 0)
            return true;
        for (int i = cast(int) nbits - 1; i >= 0; i--)
        {
            if (!writeBit(cast(uint)((val >> i) & 1UL)))
                return false;
        }
        return true;
    }

    bool writeSignedBits(int val, uint nbits)
    {
        ulong mask = (nbits == 64) ? ~0UL : ((1UL << nbits) - 1UL);
        return writeBits(cast(ulong) cast(long) val & mask, nbits);
    }

    bool writeUnary(uint zeros)
    {
        for (uint i = 0; i < zeros; i++)
        {
            if (!writeBit(0))
                return false;
        }
        return writeBit(1);
    }

    bool alignByte()
    {
        if (bitIdx > 0)
        {
            if (bytePos >= cap)
                return false;
            buf[bytePos++] = cast(ubyte)(curByte << (8 - bitIdx));
            totalBits += (8 - bitIdx);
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
    size_t totalBytes;
    size_t bytePos;
    uint bitIdx;

    void init(const(ubyte)* b, size_t nbytes)
    {
        buf = b;
        totalBytes = nbytes;
        bytePos = 0;
        bitIdx = 0;
    }

    bool readBit(uint* outBit)
    {
        if (bytePos >= totalBytes)
            return false;
        uint shift = 7 - bitIdx;
        *outBit = (buf[bytePos] >> shift) & 1;
        bitIdx++;
        if (bitIdx == 8)
        {
            bitIdx = 0;
            bytePos++;
        }
        return true;
    }

    bool readBits(uint nbits, ulong* outVal)
    {
        if (nbits == 0)
        {
            *outVal = 0;
            return true;
        }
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

    bool readSignedBits(uint nbits, int* outVal)
    {
        ulong u = 0;
        if (!readBits(nbits, &u))
            return false;
        if (nbits < 32 && (u & (1UL << (nbits - 1))) != 0)
            u |= (~0UL << nbits);
        *outVal = cast(int) cast(long) u;
        return true;
    }

    bool readUnary(uint* outZeros)
    {
        uint z = 0;
        while (true)
        {
            uint b = 0;
            if (!readBit(&b))
                return false;
            if (b == 1)
            {
                *outZeros = z;
                return true;
            }
            z++;
            if (z > 0x0010_0000)
                return false;
        }
    }

    void alignByte()
    {
        if (bitIdx > 0)
        {
            bitIdx = 0;
            bytePos++;
        }
    }
}
