module bitpack;

@nogc nothrow:

enum uint MAX_PACKED_WORDS = 2048;

struct PackedCodeVec
{
    uint numCodes;
    uint bitWidth;
    uint numWords;
    uint[MAX_PACKED_WORDS] words;
}

uint calcBitWidth(uint cardinality)
{
    if (cardinality <= 1) return 1;
    uint v = cardinality - 1;
    uint bw = 0;
    while (v != 0)
    {
        bw++;
        v >>= 1;
    }
    return bw;
}

void packCodes(const(uint)* codes, uint n, uint cardinality, PackedCodeVec* dst)
{
    uint bw = calcBitWidth(cardinality);
    dst.numCodes = n;
    dst.bitWidth = bw;

    ulong acc = 0;
    int bits = 0;
    uint wp = 0;
    ulong mask = (1UL << bw) - 1;

    for (uint i = 0; i < n; i++)
    {
        acc |= (cast(ulong) codes[i] & mask) << bits;
        bits += cast(int) bw;
        if (bits >= 32)
        {
            dst.words[wp++] = cast(uint) (acc & 0xFFFFFFFFUL);
            acc >>= 32;
            bits -= 32;
        }
    }
    if (bits > 0)
    {
        dst.words[wp++] = cast(uint) (acc & 0xFFFFFFFFUL);
    }
    dst.numWords = wp;
}

uint unpackCodeAt(const(PackedCodeVec)* vec, uint rowIdx)
{
    uint bw = vec.bitWidth;
    uint bitPos = rowIdx * bw;
    uint wordIdx = bitPos >> 5;
    uint bitOff = bitPos & 31;
    uint mask = (1u << bw) - 1u;

    ulong w = cast(ulong) vec.words[wordIdx];
    if (bitOff + bw > 32)
    {
        w |= cast(ulong) vec.words[wordIdx + 1] << 32;
    }
    return cast(uint) ((w >> bitOff) & mask);
}
