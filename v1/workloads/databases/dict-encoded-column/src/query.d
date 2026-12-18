module query;

import dict;
import bitpack;

@nogc nothrow:

uint scanCodeRange(
    const(PackedCodeVec)* vec,
    uint loCode,
    uint hiCode,
    uint* outRows
)
{
    uint n = vec.numCodes;
    uint bw = vec.bitWidth;
    uint mask = (1u << bw) - 1u;
    ulong acc = 0;
    int bits = 0;
    uint wp = 0;
    uint matches = 0;

    for (uint i = 0; i < n; i++)
    {
        while (bits < cast(int) bw)
        {
            acc |= cast(ulong) vec.words[wp++] << bits;
            bits += 32;
        }
        uint code = cast(uint) acc & mask;
        acc >>= bw;
        bits -= cast(int) bw;

        if (code >= loCode && code < hiCode)
        {
            outRows[matches++] = i;
        }
    }
    return matches;
}

uint filterSelectionByCodeRange(
    const(PackedCodeVec)* vec,
    const(uint)* inRows,
    uint inCount,
    uint loCode,
    uint hiCode,
    uint* outRows
)
{
    uint matches = 0;
    for (uint i = 0; i < inCount; i++)
    {
        uint row = inRows[i];
        uint code = unpackCodeAt(vec, row);
        if (code >= loCode && code < hiCode)
        {
            outRows[matches++] = row;
        }
    }
    return matches;
}

ulong lateMaterializeAndHash(
    const(StringDict)* regDict,
    const(PackedCodeVec)* regCodes,
    const(StringDict)* epDict,
    const(PackedCodeVec)* epCodes,
    const(uint)* selRows,
    uint selCount,
    ulong h0
)
{
    ulong h = h0;
    for (uint i = 0; i < selCount; i++)
    {
        uint row = selRows[i];
        uint rCode = unpackCodeAt(regCodes, row);
        uint eCode = unpackCodeAt(epCodes, row);

        uint rOff = regDict.offsets[rCode];
        uint rLen = regDict.offsets[rCode + 1] - rOff;
        uint eOff = epDict.offsets[eCode];
        uint eLen = epDict.offsets[eCode + 1] - eOff;

        h ^= cast(ulong) row;
        h *= 0x0000_0100_0000_01b3UL;
        for (uint j = 0; j < rLen; j++)
        {
            h ^= cast(ulong) regDict.blob[rOff + j];
            h *= 0x0000_0100_0000_01b3UL;
        }
        h ^= 0x7C; // '|'
        h *= 0x0000_0100_0000_01b3UL;
        for (uint j = 0; j < eLen; j++)
        {
            h ^= cast(ulong) epDict.blob[eOff + j];
            h *= 0x0000_0100_0000_01b3UL;
        }
    }
    return h;
}
