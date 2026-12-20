module main;

import gorilla;
import timeseries;

@nogc nothrow:

ulong fnv1aU64(ulong h, ulong v)
{
    h ^= v;
    return h * 0x0000_0100_0000_01b3UL;
}

ulong fnv1aBytes(ulong h, const(ubyte)* data, size_t len)
{
    for (size_t i = 0; i < len; i++)
    {
        h ^= cast(ulong) data[i];
        h *= 0x0000_0100_0000_01b3UL;
    }
    return h;
}

extern (C) ulong benchmark()
{
    enum size_t COUNT = 256;
    enum size_t BUF_CAP = 6144;

    ulong[COUNT] tsSrc = void;
    double[COUNT] valSrc = void;
    ubyte[BUF_CAP] compBuf = void;

    ulong hash = 0xcbf2_9ce4_8422_2325UL;

    for (uint kind = 0; kind < 4; kind++)
    {
        generateSeries(kind, tsSrc.ptr, valSrc.ptr, COUNT);

        GorillaEncoder enc = void;
        enc.init(compBuf.ptr, BUF_CAP);

        for (size_t i = 0; i < COUNT; i++)
        {
            if (!enc.encodePoint(tsSrc[i], valSrc[i]))
                return 0xdead_0001UL + kind;
        }

        size_t totalBits = enc.finish();
        if (totalBits == 0)
            return 0xdead_0010UL + kind;
        size_t totalBytes = enc.bw.bytePos;

        hash = fnv1aU64(hash, cast(ulong) totalBits);
        hash = fnv1aU64(hash, cast(ulong) totalBytes);
        hash = fnv1aU64(hash, enc.stats.zeroXor);
        hash = fnv1aU64(hash, enc.stats.reusedWindow);
        hash = fnv1aU64(hash, enc.stats.newWindow);
        for (size_t b = 0; b < 5; b++)
            hash = fnv1aU64(hash, enc.stats.dodBuckets[b]);
        hash = fnv1aBytes(hash, compBuf.ptr, totalBytes);

        // Decode & verify bit-exact round-trip of timestamps and IEEE-754 bit patterns
        GorillaDecoder dec = void;
        dec.init(compBuf.ptr, totalBits, COUNT);

        for (size_t i = 0; i < COUNT; i++)
        {
            ulong outTs = 0;
            double outVal = 0.0;
            if (!dec.decodePoint(&outTs, &outVal))
                return 0xdead_0020UL + kind;
            if (outTs != tsSrc[i])
                return 0xdead_0030UL + kind;
            ulong expBits = doubleToBits(valSrc[i]);
            ulong gotBits = doubleToBits(outVal);
            if (expBits != gotBits)
                return 0xdead_0040UL + kind;
            hash = fnv1aU64(hash, outTs);
            hash = fnv1aU64(hash, gotBits);
        }

        if (dec.br.bitPos != totalBits)
            return 0xdead_0050UL + kind;
    }

    return hash;
}
