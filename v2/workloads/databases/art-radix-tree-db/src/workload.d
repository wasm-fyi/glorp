module workload;

import types;
import art;

@nogc nothrow:

private void makeTable0Key(ubyte* outKey, ushort tenant, ulong prefixTag, ubyte fanoutByte, uint ts, uint rowId) {
    outKey[0] = 0x10;
    outKey[1] = cast(ubyte)(tenant >> 8);
    outKey[2] = cast(ubyte)(tenant);
    writeU64BE(outKey + 3, prefixTag);
    outKey[11] = fanoutByte;
    writeU32BE(outKey + 12, ts);
    writeU32BE(outKey + 16, rowId);
}

private void makeTable1Key(ubyte* outKey, uint group, ubyte branch, uint seq) {
    // 28-byte key with 18-byte shared prefix per group (> MAX_PREFIX_LEN = 12)
    outKey[0] = 0x20;
    outKey[1] = cast(ubyte)(group & 0xFF);
    for (uint i = 2; i < 20; i++) {
        outKey[i] = cast(ubyte)((group * 37 + i * 13) & 0xFF);
    }
    outKey[20] = branch;
    writeU32BE(outKey + 21, seq);
    outKey[25] = cast(ubyte)(seq ^ 0x5A);
    outKey[26] = cast(ubyte)((seq >> 8) ^ 0xA5);
    outKey[27] = 0x01;
}

private void makeTable2Key(ubyte* outKey, ushort part, ulong k64, uint subId) {
    outKey[0] = 0x30;
    outKey[1] = cast(ubyte)(part >> 8);
    outKey[2] = cast(ubyte)(part);
    writeU64BE(outKey + 3, k64);
    writeU32BE(outKey + 11, subId);
    outKey[15] = 0x01;
}

ulong verifyArtKat() {
    ArtTree tree;
    tree.root = null;

    ubyte[28] kbuf;
    // 1. Insert 256 keys differing at byte 20 with identical 20-byte prefix
    // Exercises prefixLen > MAX_PREFIX_LEN + Node4 -> Node16 -> Node48 -> Node256
    for (uint i = 0; i < 256; i++) {
        uint perm = (i * 73 + 19) & 0xFF;
        makeTable1Key(kbuf.ptr, 7, cast(ubyte) perm, perm * 11u);
        if (!artInsert(tree, kbuf.ptr, 28, cast(ulong)(perm * 1000u + 7u), i + 1)) {
            return 0xDEAD0001UL;
        }
    }

    if (tree.stats.numLeaves != 256) return 0xDEAD0002UL;
    if (tree.stats.numNode256 == 0) return 0xDEAD0003UL;

    // 2. Lookup all 256 keys
    for (uint i = 0; i < 256; i++) {
        makeTable1Key(kbuf.ptr, 7, cast(ubyte) i, i * 11u);
        ArtLeaf* lf = artLookup(tree, kbuf.ptr, 28);
        if (lf is null || lf.value != cast(ulong)(i * 1000u + 7u)) {
            return 0xDEAD0004UL;
        }
    }

    // 3. Trigger deep prefix split at byte 10 (< MAX_PREFIX_LEN) and byte 15 (> MAX_PREFIX_LEN)
    makeTable1Key(kbuf.ptr, 7, 42, 42 * 11u);
    kbuf[10] ^= 0x01;
    artInsert(tree, kbuf.ptr, 28, 999001UL, 300);
    kbuf[10] ^= 0x01;
    kbuf[15] ^= 0x02;
    artInsert(tree, kbuf.ptr, 28, 999002UL, 301);

    // Verify full range scan counts 258 strictly sorted keys
    ubyte[28] low;
    ubyte[28] high;
    memset(low.ptr, 0x00, 28);
    memset(high.ptr, 0xFF, 28);
    ScanAccumulator sc = artRangeScan(tree, low.ptr, 28, high.ptr, 28);
    if (sc.orderViolated || sc.count != 258) {
        return 0xDEAD0005UL;
    }

    // 4. Delete 254 keys from group 7 to force 256 -> 48 -> 16 -> 4 demotions
    for (uint i = 0; i < 254; i++) {
        makeTable1Key(kbuf.ptr, 7, cast(ubyte) i, i * 11u);
        if (!artErase(tree, kbuf.ptr, 28)) {
            return 0xDEAD0006UL;
        }
    }
    if (tree.stats.demotions < 3) return 0xDEAD0007UL;

    // 5. Verify deleted keys are gone and remaining 2 keys exist
    for (uint i = 0; i < 256; i++) {
        makeTable1Key(kbuf.ptr, 7, cast(ubyte) i, i * 11u);
        ArtLeaf* lf = artLookup(tree, kbuf.ptr, 28);
        if (i < 254) {
            if (lf !is null) return 0xDEAD0008UL;
        } else {
            if (lf is null || lf.value != cast(ulong)(i * 1000u + 7u)) return 0xDEAD0009UL;
        }
    }

    return 0;
}

ulong runArtWorkload() {
    ArtTree tree;
    tree.root = null;

    ulong h = 14695981039346656037UL;
    ulong rng = 0x517cc1b727220a95UL;
    ubyte[28] kbuf;

    // Phase 1: Populate Table 0 with multi-fanout clusters (Node4/16/48/256)
    for (uint c = 0; c < 18; c++) {
        ushort tenant = cast(ushort)(c / 3);
        ulong ptag = 0xCAFE000000000000UL | (cast(ulong) c << 16) | (c * 19u);
        uint fan = (c % 4 == 0) ? 72 : ((c % 4 == 1) ? 24 : ((c % 4 == 2) ? 14 : 6));
        for (uint f = 0; f < fan; f++) {
            ubyte fb = cast(ubyte)((f * 17 + c * 5) & 0xFF);
            uint ts = 10000u + c * 500u + f;
            uint rowId = c * 1000u + f;
            makeTable0Key(kbuf.ptr, tenant, ptag, fb, ts, rowId);
            ulong val = (cast(ulong) rowId << 24) ^ splitmix64(rng);
            artInsert(tree, kbuf.ptr, 20, val, rowId + 1);
        }
    }

    // Phase 2: Populate Table 1 with deep shared prefixes (>12B) + prefix splits
    for (uint g = 0; g < 16; g++) {
        for (uint b = 0; b < 22; b++) {
            ubyte br = cast(ubyte)((b * 11 + g * 3) & 0xFF);
            uint seq = g * 256u + b;
            makeTable1Key(kbuf.ptr, g, br, seq);
            artInsert(tree, kbuf.ptr, 28, splitmix64(rng), seq + 100);
            if ((b & 3) == 0) {
                // Split inside deep prefix
                kbuf[14] ^= 0x04;
                artInsert(tree, kbuf.ptr, 28, splitmix64(rng), seq + 5000);
            }
        }
    }

    // Phase 3: Populate Table 2 dense & sparse 16-byte keys
    for (uint i = 0; i < 900; i++) {
        ushort part = cast(ushort)(i % 9);
        ulong k64 = (cast(ulong)(i / 9) << 12) | (splitmix64(rng) & 0xFFFUL);
        makeTable2Key(kbuf.ptr, part, k64, i);
        artInsert(tree, kbuf.ptr, 16, cast(ulong) i * 0x9e3779b97f4a7c15UL, i + 1);
    }

    // Phase 4: Mixed point lookups (hits & misses) + upserts
    uint hits = 0;
    uint misses = 0;
    for (uint q = 0; q < 1400; q++) {
        uint kind = q % 3;
        if (kind == 0) {
            uint c = q % 18;
            uint fan = (c % 4 == 0) ? 72 : ((c % 4 == 1) ? 24 : ((c % 4 == 2) ? 14 : 6));
            uint f = (q * 7) % (fan + 4);
            ushort tenant = cast(ushort)(c / 3);
            ulong ptag = 0xCAFE000000000000UL | (cast(ulong) c << 16) | (c * 19u);
            ubyte fb = cast(ubyte)((f * 17 + c * 5) & 0xFF);
            makeTable0Key(kbuf.ptr, tenant, ptag, fb, 10000u + c * 500u + f, c * 1000u + f);
            ArtLeaf* lf = artLookup(tree, kbuf.ptr, 20);
            if (lf !is null) {
                hits++;
                h = fnv1a64Update(h, lf.value ^ lf.checksum);
                if ((q & 7) == 0) {
                    artInsert(tree, kbuf.ptr, 20, lf.value ^ 0xA5A5A5A5A5A5A5A5UL, lf.versionId + 1);
                }
            } else {
                misses++;
            }
        } else if (kind == 1) {
            uint g = q % 16;
            uint b = (q / 16) % 26;
            ubyte br = cast(ubyte)((b * 11 + g * 3) & 0xFF);
            makeTable1Key(kbuf.ptr, g, br, g * 256u + b);
            ArtLeaf* lf = artLookup(tree, kbuf.ptr, 28);
            if (lf !is null) {
                hits++;
                h = fnv1a64Update(h, lf.value);
            } else {
                misses++;
            }
        } else {
            ushort part = cast(ushort)(q % 9);
            makeTable2Key(kbuf.ptr, part, cast(ulong)(q * 13u), q);
            ArtLeaf* lf = artLookup(tree, kbuf.ptr, 16);
            if (lf !is null) {
                hits++;
                h = fnv1a64Update(h, lf.value);
            } else {
                misses++;
            }
        }
    }

    // Phase 5: Delete pass triggering node shrinking + prefix collapses, then re-insert subset
    uint erased = 0;
    for (uint c = 0; c < 18; c += 2) {
        ushort tenant = cast(ushort)(c / 3);
        ulong ptag = 0xCAFE000000000000UL | (cast(ulong) c << 16) | (c * 19u);
        uint fan = (c % 4 == 0) ? 72 : 14;
        for (uint f = 0; f + 3 < fan; f++) {
            ubyte fb = cast(ubyte)((f * 17 + c * 5) & 0xFF);
            makeTable0Key(kbuf.ptr, tenant, ptag, fb, 10000u + c * 500u + f, c * 1000u + f);
            if (artErase(tree, kbuf.ptr, 20)) erased++;
        }
    }

    for (uint c = 0; c < 18; c += 4) {
        ushort tenant = cast(ushort)(c / 3);
        ulong ptag = 0xCAFE000000000000UL | (cast(ulong) c << 16) | (c * 19u);
        for (uint f = 0; f < 10; f++) {
            ubyte fb = cast(ubyte)((f * 17 + c * 5) & 0xFF);
            makeTable0Key(kbuf.ptr, tenant, ptag, fb, 10000u + c * 500u + f, c * 1000u + f);
            artInsert(tree, kbuf.ptr, 20, splitmix64(rng), 900 + f);
        }
    }

    // Phase 6: Full and bounded range scans verifying sorted order
    ubyte[28] low;
    ubyte[28] high;
    memset(low.ptr, 0x00, 28);
    memset(high.ptr, 0xFF, 28);
    ScanAccumulator fullScan = artRangeScan(tree, low.ptr, 28, high.ptr, 28);
    if (fullScan.orderViolated) return 0xDEAD0010UL;

    // Bounded scan on Table 1 groups 3..10
    memset(low.ptr, 0x00, 28);
    memset(high.ptr, 0xFF, 28);
    low[0] = 0x20; low[1] = 3;
    high[0] = 0x20; high[1] = 10;
    ScanAccumulator subScan = artRangeScan(tree, low.ptr, 28, high.ptr, 28);
    if (subScan.orderViolated) return 0xDEAD0011UL;

    h = fnv1a64Update(h, fullScan.hash);
    h = fnv1a64Update(h, fullScan.sumValues);
    h = fnv1a64Update(h, subScan.hash);
    h = fnv1a64Update(h, cast(ulong) fullScan.count | (cast(ulong) subScan.count << 32));
    h = fnv1a64Update(h, cast(ulong) hits | (cast(ulong) misses << 32));
    h = fnv1a64Update(h, cast(ulong) erased | (cast(ulong) tree.stats.numLeaves << 32));
    h = fnv1a64Update(h, cast(ulong) tree.stats.promotions | (cast(ulong) tree.stats.demotions << 32));
    h = fnv1a64Update(h, cast(ulong) tree.stats.prefixSplits | (cast(ulong) tree.stats.prefixCollapses << 32));
    h = fnv1a64Update(h, cast(ulong) tree.stats.simdProbes);
    return h;
}
