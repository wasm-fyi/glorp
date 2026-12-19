module main;

import arena;
import skiplist;
import sstable;
import compactor;

@nogc nothrow:

// 16 MiB linear memory64 arenas (memtable + SSTable storage)
enum ulong MEM_ARENA_CAP = 512 * 1024;
enum ulong SST_ARENA_CAP = 4 * 1024 * 1024;

__gshared ubyte[MEM_ARENA_CAP] gMemBuf;
__gshared ubyte[SST_ARENA_CAP] gSstBuf;
__gshared LsmEngine gEngine;

private uint formatKey(ubyte* buf, uint id) {
    // "edge:k:000000" (13 bytes, lexicographically sortable!)
    static immutable char[7] prefix = "edge:k:";
    for (uint i = 0; i < 7; i++) buf[i] = cast(ubyte)prefix[i];
    uint v = id;
    for (int pos = 12; pos >= 7; pos--) {
        buf[pos] = cast(ubyte)('0' + (v % 10));
        v /= 10;
    }
    return 13;
}

private uint formatVal(ubyte* buf, uint keyId, uint gen) {
    // 40-byte deterministic Edge KV value payload
    static immutable char[8] hdr = "pop=sjc;";
    for (uint i = 0; i < 8; i++) buf[i] = cast(ubyte)hdr[i];
    ulong s = (cast(ulong)keyId * 0x9e3779b97f4a7c15UL) ^ (cast(ulong)gen * 0xbf58476d1ce4e5b9UL);
    for (uint i = 8; i < 40; i++) {
        s ^= s >> 12;
        s ^= s << 25;
        s ^= s >> 27;
        buf[i] = cast(ubyte)('a' + ((s * 0x2545F4914F6CDD1DUL) & 15));
    }
    return 40;
}

private ulong mix64(ulong h, ulong v) {
    h ^= v;
    h *= 0x100000001b3UL;
    return h;
}

extern(C) ulong benchmark() {
    gEngine.init(gMemBuf.ptr, MEM_ARENA_CAP, gSstBuf.ptr, SST_ARENA_CAP);

    XorShift64 rng;
    rng.reset(0x5544_3322_1100_FEEDUL);

    enum uint KEY_SPACE = 1600;
    ubyte[KEY_SPACE] expectedGen;
    bool[KEY_SPACE] isDeleted;
    for (uint i = 0; i < KEY_SPACE; i++) {
        expectedGen[i] = 0;
        isDeleted[i] = true;
    }

    ubyte[16] kbuf;
    ubyte[48] vbuf;

    // Phase 1: Write 4,200 puts, overwrites, and tombstones across skip-list memtable flushes & L0->L1 compactions
    for (uint op = 0; op < 4200; op++) {
        uint id = cast(uint)(rng.next() % KEY_SPACE);
        uint klen = formatKey(kbuf.ptr, id);
        if ((op % 7) == 0 && !isDeleted[id]) {
            gEngine.del(kbuf[0 .. klen]);
            isDeleted[id] = true;
        } else {
            expectedGen[id] = cast(ubyte)((expectedGen[id] + 1) & 0xFF);
            isDeleted[id] = false;
            uint vlen = formatVal(vbuf.ptr, id, expectedGen[id]);
            gEngine.put(kbuf[0 .. klen], vbuf[0 .. vlen]);
        }
        // Trigger an extra mid-workload flush to exercise multi-L0 overlap
        if (op == 1800 || op == 3100) {
            gEngine.flushMemtable();
        }
    }

    // Phase 2: Point lookup verification over entire keyspace + 400 non-existent keys
    ulong h = 0xcbf29ce484222325UL;
    h = mix64(h, gEngine.flushCount);
    h = mix64(h, gEngine.compactionCount);
    h = mix64(h, gEngine.l0Count);
    h = mix64(h, gEngine.l1Count);

    uint liveVerified = 0;
    uint deletedVerified = 0;
    for (uint id = 0; id < KEY_SPACE; id++) {
        uint klen = formatKey(kbuf.ptr, id);
        LookupResult res = gEngine.get(kbuf[0 .. klen]);
        if (isDeleted[id]) {
            if (res.status == LookupStatus.FoundValue) {
                assert(0);
            }
            deletedVerified++;
        } else {
            if (res.status != LookupStatus.FoundValue) {
                assert(0);
            }
            uint vlen = formatVal(vbuf.ptr, id, expectedGen[id]);
            if (compareBytes(res.value, vbuf[0 .. vlen]) != 0) {
                assert(0);
            }
            liveVerified++;
            h = mix64(h, hashBytes64(res.value, id));
        }
    }

    // Negative lookups exercising Bloom filters across L0 & L1
    for (uint miss = 5000; miss < 5400; miss++) {
        uint klen = formatKey(kbuf.ptr, miss);
        LookupResult res = gEngine.get(kbuf[0 .. klen]);
        if (res.status != LookupStatus.NotFound) {
            assert(0);
        }
    }

    // Phase 3: Final compaction & L1 SSTable integrity scan
    gEngine.flushMemtable();
    gEngine.compactL0ToL1();

    uint totalL1Entries = 0;
    for (uint i = 0; i < gEngine.l1Count; i++) {
        const(SSTable)* t = &gEngine.tables[gEngine.l1Ids[i]];
        totalL1Entries += t.entryCount;
        h = mix64(h, t.entryCount);
        h = mix64(h, t.minSeq);
        h = mix64(h, t.maxSeq);
    }

    if (totalL1Entries != liveVerified) {
        assert(0);
    }

    h = mix64(h, liveVerified);
    h = mix64(h, deletedVerified);
    h = mix64(h, gEngine.bloomFilteredMisses);
    return h;
}
