module compactor;

import arena;
import skiplist;
import sstable;

@nogc nothrow:

enum uint L1_SPLIT_ENTRIES = 192;

struct LsmEngine {
    @nogc nothrow:
    ByteArena64 memArena;
    ByteArena64 sstArena;
    SkipListMemtable memtable;

    SSTable[MAX_SSTABLES] tables;
    uint[MAX_SSTABLES] l0Ids;
    uint l0Count;
    uint[MAX_SSTABLES] l1Ids;
    uint l1Count;

    uint nextTableId;
    ulong nextSeqno;
    ulong flushCount;
    ulong compactionCount;
    ulong bloomFilteredMisses;

    void init(ubyte* memBuf, ulong memCap, ubyte* sstBuf, ulong sstCap) {
        memArena.init(memBuf, memCap);
        sstArena.init(sstBuf, sstCap);
        memtable.init(&memArena, 0xCAFE_BABE_2026_1218UL);
        for (uint i = 0; i < MAX_SSTABLES; i++) tables[i].reset();
        l0Count = 0;
        l1Count = 0;
        nextTableId = 1;
        nextSeqno = 1;
        flushCount = 0;
        compactionCount = 0;
        bloomFilteredMisses = 0;
    }

    private int allocTableSlot() {
        for (int i = 0; i < MAX_SSTABLES; i++) {
            if (!tables[i].active) return i;
        }
        return -1;
    }

    void put(const(ubyte)[] key, const(ubyte)[] val) {
        if (memtable.isFull()) {
            flushMemtable();
        }
        ulong seq = nextSeqno++;
        if (!memtable.insert(key, val, seq, false)) {
            flushMemtable();
            memtable.insert(key, val, seq, false);
        }
    }

    void del(const(ubyte)[] key) {
        if (memtable.isFull()) {
            flushMemtable();
        }
        ulong seq = nextSeqno++;
        if (!memtable.insert(key, null, seq, true)) {
            flushMemtable();
            memtable.insert(key, null, seq, true);
        }
    }

    void flushMemtable() {
        if (memtable.entryCount() == 0) return;
        int slot = allocTableSlot();
        if (slot < 0) {
            compactL0ToL1();
            slot = allocTableSlot();
            if (slot < 0) return;
        }

        SSTBuilder builder;
        builder.begin(&tables[slot], &sstArena, nextTableId++, 0);

        // Deduplicate same-key MVCC entries while flushing sorted skip-list (newest seqno comes first)
        uint cur = memtable.firstNode();
        const(ubyte)[] prevKey = null;
        bool hasPrev = false;
        while (cur != SKIP_NULL) {
            const(SkipNode)* n = &memtable.nodes[cur];
            const(ubyte)[] k = memArena.slice(n.keyOff, n.keyLen);
            if (!hasPrev || compareBytes(k, prevKey) != 0) {
                const(ubyte)[] v = n.tombstone ? null : memArena.slice(n.valOff, n.valLen);
                builder.addEntry(k, v, n.seqno, n.tombstone);
                prevKey = k;
                hasPrev = true;
            }
            cur = memtable.nextNode(cur);
        }
        builder.finish();

        if (l0Count < MAX_SSTABLES) {
            l0Ids[l0Count++] = cast(uint)slot;
        }
        flushCount++;
        memtable.reset();
        memArena.reset();

        if (l0Count >= 4) {
            compactL0ToL1();
        }
    }

    // Multi-way k-merge compaction across all L0 + L1 SSTables into clean sorted non-overlapping L1 SSTables
    void compactL0ToL1() {
        if (l0Count == 0) return;

        SSTCursor[MAX_SSTABLES] cursors;
        uint cursorCount = 0;
        for (uint i = 0; i < l0Count; i++) {
            uint slot = l0Ids[i];
            cursors[cursorCount++].init(&tables[slot], &sstArena);
        }
        for (uint i = 0; i < l1Count; i++) {
            uint slot = l1Ids[i];
            cursors[cursorCount++].init(&tables[slot], &sstArena);
        }

        uint[MAX_SSTABLES] newL1;
        uint newL1Count = 0;

        SSTBuilder builder;
        bool builderOpen = false;
        uint inCurOut = 0;

        ubyte[64] lastEmittedKey;
        uint lastEmittedLen = 0;
        bool hasLastEmitted = false;

        while (true) {
            int bestIdx = -1;
            for (uint i = 0; i < cursorCount; i++) {
                if (!cursors[i].valid) continue;
                if (bestIdx < 0) {
                    bestIdx = cast(int)i;
                } else {
                    int c = compareBytes(cursors[i].key, cursors[bestIdx].key);
                    if (c < 0 || (c == 0 && cursors[i].seqno > cursors[bestIdx].seqno)) {
                        bestIdx = cast(int)i;
                    }
                }
            }
            if (bestIdx < 0) break;

            const(ubyte)[] k = cursors[bestIdx].key;
            const(ubyte)[] v = cursors[bestIdx].val;
            ulong seq = cursors[bestIdx].seqno;
            bool tomb = cursors[bestIdx].tombstone;

            bool sameAsLast = hasLastEmitted &&
                compareBytes(k, lastEmittedKey[0 .. lastEmittedLen]) == 0;

            if (!sameAsLast) {
                // Record newest version of this key
                lastEmittedLen = cast(uint)(k.length <= 64 ? k.length : 64);
                for (uint j = 0; j < lastEmittedLen; j++) lastEmittedKey[j] = k[j];
                hasLastEmitted = true;

                // Bottommost level L1 drops tombstones!
                if (!tomb) {
                    if (!builderOpen) {
                        int s = allocTableSlot();
                        if (s < 0) break;
                        builder.begin(&tables[s], &sstArena, nextTableId++, 1);
                        newL1[newL1Count++] = cast(uint)s;
                        builderOpen = true;
                        inCurOut = 0;
                    }
                    builder.addEntry(k, v, seq, false);
                    inCurOut++;
                    if (inCurOut >= L1_SPLIT_ENTRIES && newL1Count < MAX_SSTABLES) {
                        builder.finish();
                        builderOpen = false;
                    }
                }
            }

            cursors[bestIdx].advance();
        }

        if (builderOpen) {
            builder.finish();
        }

        // Deactivate old L0 and old L1 SSTables
        for (uint i = 0; i < l0Count; i++) tables[l0Ids[i]].reset();
        for (uint i = 0; i < l1Count; i++) tables[l1Ids[i]].reset();

        l0Count = 0;
        l1Count = newL1Count;
        for (uint i = 0; i < newL1Count; i++) l1Ids[i] = newL1[i];
        compactionCount++;
    }

    LookupResult get(const(ubyte)[] key) {
        // 1. Check active skip-list memtable
        LookupResult r = memtable.get(key, ulong.max);
        if (r.status != LookupStatus.NotFound) return r;

        // 2. Check L0 SSTables from newest to oldest
        for (int i = cast(int)l0Count - 1; i >= 0; i--) {
            const(SSTable)* t = &tables[l0Ids[i]];
            if (!t.bloom.mayContain(key)) {
                bloomFilteredMisses++;
            }
            r = lookupSSTable(t, &sstArena, key);
            if (r.status != LookupStatus.NotFound) return r;
        }

        // 3. Binary search non-overlapping L1 SSTables
        uint lo = 0;
        uint hi = l1Count;
        while (lo < hi) {
            uint mid = lo + (hi - lo) / 2;
            const(SSTable)* t = &tables[l1Ids[mid]];
            if (compareBytes(key, sstArena.slice(t.minKeyOff, t.minKeyLen)) < 0) {
                hi = mid;
            } else if (compareBytes(key, sstArena.slice(t.maxKeyOff, t.maxKeyLen)) > 0) {
                lo = mid + 1;
            } else {
                if (!t.bloom.mayContain(key)) bloomFilteredMisses++;
                return lookupSSTable(t, &sstArena, key);
            }
        }
        return LookupResult(LookupStatus.NotFound, null, 0);
    }
}
