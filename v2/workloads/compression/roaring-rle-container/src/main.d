module main;

import roaring;

uint xorshift32(uint x) @nogc nothrow {
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    return x;
}

ulong fnv1a64(ulong h, ulong v) @nogc nothrow {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

enum uint NUM_CHUNKS = 12;

struct BitmapSet {
    Container[NUM_CHUNKS] chunks;
}

BitmapSet buildDataset(uint seed, uint bias) @nogc nothrow {
    BitmapSet bm;
    uint rng = seed;
    for (uint k = 0; k < NUM_CHUNKS; k++) {
        bm.chunks[k] = makeArrayContainer(ARRAY_MAX_CARD);
        uint mode = (k + bias) % 3;
        if (mode == 0) {
            // Sparse random array (< 1000 elems)
            for (uint i = 0; i < 650; i++) {
                rng = xorshift32(rng);
                addValueToContainer(bm.chunks[k], cast(ushort)((rng ^ (i * 13)) & 0xFFFF));
            }
        } else if (mode == 1) {
            // Dense bitset (> 5000 elems)
            for (uint i = 0; i < 6400; i++) {
                rng = xorshift32(rng);
                addValueToContainer(bm.chunks[k], cast(ushort)(((i * 9) ^ (rng >> 11)) & 0xFFFF));
            }
        } else {
            // Contiguous RLE runs
            for (uint r = 0; r < 18; r++) {
                rng = xorshift32(rng);
                ushort s = cast(ushort)((r * 3200 + (rng & 511)) & 0xEFFF);
                ushort e = cast(ushort)(s + 180 + (rng & 255));
                addRangeToContainer(bm.chunks[k], s, e);
            }
        }
        bm.chunks[k] = runOptimize(bm.chunks[k]);
    }
    return bm;
}

extern(C) ulong benchmark() @nogc nothrow {
    glorp_heap_reset();

    BitmapSet a = buildDataset(0x13579BDFU, 0);
    BitmapSet b = buildDataset(0x2468ACE1U, 1);
    BitmapSet c = buildDataset(0xCAFEBABEU, 2);

    ubyte* serBuf = cast(ubyte*)glorp_malloc(16384);
    ulong h = 14695981039346656037UL;

    for (uint k = 0; k < NUM_CHUNKS; k++) {
        Container ab = containerUnion(a.chunks[k], b.chunks[k]);
        Container abc = containerIntersect(ab, c.chunks[k]);
        Container abInt = containerIntersect(a.chunks[k], b.chunks[k]);
        Container diff = containerDifference(abc, abInt);

        h = fnv1a64(h, diff.kind);
        h = fnv1a64(h, diff.cardinality);
        h = fnv1a64(h, diff.length);

        // Serialize and deserialize round-trip check
        uint serBytes = serializeContainer(diff, serBuf);
        h = fnv1a64(h, serBytes);

        uint consumed = 0;
        Container rt = deserializeContainer(serBuf, &consumed);
        if (consumed != serBytes || rt.cardinality != diff.cardinality || rt.kind != diff.kind) {
            return 0xDEAD0001UL;
        }

        // Spot-check membership queries across all 65536 values in chunk
        uint rng = 0xDEADBEEFU ^ k;
        for (uint q = 0; q < 256; q++) {
            rng = xorshift32(rng);
            ushort val = cast(ushort)(rng & 0xFFFF);
            bool c1 = containerContains(diff, val);
            bool c2 = containerContains(rt, val);
            if (c1 != c2) return 0xDEAD0002UL;
            h = fnv1a64(h, c1 ? 1UL : 0UL);
        }
    }

    return h;
}
