module zobrist_tt;

import types;

enum int TT_BITS = 15;
enum int TT_SIZE = 1 << TT_BITS; // 32,768 entries
enum int TT_MASK = TT_SIZE - 1;

struct TTEntry {
    ulong key;        // full Zobrist hash (boxes + canonical player)
    ulong boxHash;    // boxes-only Zobrist hash for Hungarian caching
    short bestG;      // smallest g seen in current IDA* iteration
    short cachedH;    // cached Hungarian lower bound (-1 if none)
    ushort iterStamp; // current IDA* bound stamp
    ushort levelTag;  // level generation tag (avoids full clears between levels)
}

struct ZobristTT {
    TTEntry[TT_SIZE] entries;
    ushort currentTag;
    ushort currentIter;

    void resetAll() @nogc nothrow {
        currentTag = 1;
        currentIter = 1;
        for (int i = 0; i < TT_SIZE; i++) {
            entries[i].key = 0;
            entries[i].boxHash = 0;
            entries[i].bestG = 30000;
            entries[i].cachedH = -1;
            entries[i].iterStamp = 0;
            entries[i].levelTag = 0;
        }
    }

    void beginLevel() @nogc nothrow {
        currentTag++;
        if (currentTag == 0) {
            resetAll();
        }
        currentIter = 1;
    }

    void beginIteration() @nogc nothrow {
        currentIter++;
        if (currentIter == 0) {
            beginLevel();
        }
    }

    // Probe TT:
    //   returns true if state should be pruned as already visited at <= g in this iteration.
    //   sets outCachedH to cached Hungarian lower bound (or -1 on miss).
    pragma(inline, true)
    bool probe(ulong fullKey, ulong boxKey, int g, out int outCachedH) @nogc nothrow {
        outCachedH = -1;
        uint idx = cast(uint)(fullKey ^ (fullKey >> 17)) & TT_MASK;
        TTEntry* e = &entries[idx];

        if (e.levelTag == currentTag) {
            if (e.boxHash == boxKey && e.cachedH >= 0) {
                outCachedH = e.cachedH;
            }
            if (e.key == fullKey && e.iterStamp == currentIter && e.bestG <= g) {
                return true;
            }
        }
        return false;
    }

    pragma(inline, true)
    void store(ulong fullKey, ulong boxKey, int g, int h) @nogc nothrow {
        uint idx = cast(uint)(fullKey ^ (fullKey >> 17)) & TT_MASK;
        TTEntry* e = &entries[idx];
        e.key = fullKey;
        e.boxHash = boxKey;
        e.bestG = cast(short)g;
        e.cachedH = cast(short)h;
        e.iterStamp = currentIter;
        e.levelTag = currentTag;
    }
}
