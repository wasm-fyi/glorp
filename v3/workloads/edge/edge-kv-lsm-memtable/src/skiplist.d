module skiplist;

import arena;

@nogc nothrow:

enum uint MAX_LEVEL = 12;
enum uint MAX_SKIP_NODES = 1024;
enum uint SKIP_NULL = uint.max;

struct SkipNode {
    ulong keyOff;
    uint keyLen;
    ulong valOff;
    uint valLen;
    ulong seqno;
    bool tombstone;
    ubyte height;
    uint[MAX_LEVEL] next;
}

enum LookupStatus : ubyte {
    NotFound = 0,
    FoundValue = 1,
    Deleted = 2,
}

struct LookupResult {
    LookupStatus status;
    const(ubyte)[] value;
    ulong seqno;
}

struct SkipListMemtable {
    @nogc nothrow:
    SkipNode[MAX_SKIP_NODES] nodes;
    uint nodeCount;
    uint maxHeight;
    XorShift64 rng;
    ByteArena64* kvArena;
    ulong approxBytes;

    void init(ByteArena64* arenaPtr, ulong seed) {
        kvArena = arenaPtr;
        rng.reset(seed);
        reset();
    }

    void reset() {
        nodeCount = 1; // node 0 is sentinel head
        maxHeight = 1;
        approxBytes = 0;
        nodes[0].height = MAX_LEVEL;
        nodes[0].keyOff = 0;
        nodes[0].keyLen = 0;
        nodes[0].valOff = 0;
        nodes[0].valLen = 0;
        nodes[0].seqno = 0;
        nodes[0].tombstone = false;
        for (uint l = 0; l < MAX_LEVEL; l++) {
            nodes[0].next[l] = SKIP_NULL;
        }
    }

    private ubyte randomHeight() {
        ubyte h = 1;
        while (h < MAX_LEVEL && (rng.next() & 3UL) == 0) {
            h++;
        }
        return h;
    }

    // Order by (key ASC, seqno DESC)
    private int compareNodeToKey(uint nodeIdx, const(ubyte)[] key, ulong seqno) const {
        const(SkipNode)* n = &nodes[nodeIdx];
        const(ubyte)[] nk = kvArena.slice(n.keyOff, n.keyLen);
        int c = compareBytes(nk, key);
        if (c != 0) return c;
        if (n.seqno == seqno) return 0;
        return n.seqno > seqno ? -1 : 1;
    }

    bool isFull() const {
        return nodeCount >= MAX_SKIP_NODES - 1;
    }

    uint entryCount() const {
        return nodeCount - 1;
    }

    bool insert(const(ubyte)[] key, const(ubyte)[] val, ulong seqno, bool tombstone) {
        if (isFull()) return false;

        uint[MAX_LEVEL] prev;
        uint cur = 0;
        for (int lvl = cast(int)maxHeight - 1; lvl >= 0; lvl--) {
            uint nxt = nodes[cur].next[lvl];
            while (nxt != SKIP_NULL && compareNodeToKey(nxt, key, seqno) < 0) {
                cur = nxt;
                nxt = nodes[cur].next[lvl];
            }
            prev[lvl] = cur;
        }

        ulong kOff = kvArena.allocCopy(key);
        if (kOff == ulong.max) return false;
        ulong vOff = 0;
        if (!tombstone && val.length > 0) {
            vOff = kvArena.allocCopy(val);
            if (vOff == ulong.max) return false;
        }

        ubyte h = randomHeight();
        if (h > maxHeight) {
            for (uint l = maxHeight; l < h; l++) {
                prev[l] = 0;
            }
            maxHeight = h;
        }

        uint newIdx = nodeCount++;
        nodes[newIdx].keyOff = kOff;
        nodes[newIdx].keyLen = cast(uint)key.length;
        nodes[newIdx].valOff = vOff;
        nodes[newIdx].valLen = tombstone ? 0 : cast(uint)val.length;
        nodes[newIdx].seqno = seqno;
        nodes[newIdx].tombstone = tombstone;
        nodes[newIdx].height = h;

        for (uint l = 0; l < h; l++) {
            nodes[newIdx].next[l] = nodes[prev[l]].next[l];
            nodes[prev[l]].next[l] = newIdx;
        }

        approxBytes += key.length + val.length + 64;
        return true;
    }

    LookupResult get(const(ubyte)[] key, ulong maxSeqno) const {
        uint cur = 0;
        for (int lvl = cast(int)maxHeight - 1; lvl >= 0; lvl--) {
            uint nxt = nodes[cur].next[lvl];
            while (nxt != SKIP_NULL && compareNodeToKey(nxt, key, maxSeqno) < 0) {
                cur = nxt;
                nxt = nodes[cur].next[lvl];
            }
        }
        uint cand = nodes[cur].next[0];
        while (cand != SKIP_NULL) {
            const(SkipNode)* n = &nodes[cand];
            const(ubyte)[] nk = kvArena.slice(n.keyOff, n.keyLen);
            int c = compareBytes(nk, key);
            if (c != 0) break;
            if (n.seqno <= maxSeqno) {
                if (n.tombstone) {
                    return LookupResult(LookupStatus.Deleted, null, n.seqno);
                }
                return LookupResult(LookupStatus.FoundValue, kvArena.slice(n.valOff, n.valLen), n.seqno);
            }
            cand = n.next[0];
        }
        return LookupResult(LookupStatus.NotFound, null, 0);
    }

    uint firstNode() const {
        return nodes[0].next[0];
    }

    uint nextNode(uint idx) const {
        return nodes[idx].next[0];
    }
}
