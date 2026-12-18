module memo;

@nogc nothrow:

enum MemoStatus : ubyte {
    EMPTY = 0,
    FAIL = 1,
    MATCH = 2
}

enum MEMO_CAP = 16384; // power of 2
enum MEMO_MASK = MEMO_CAP - 1;

struct MemoEntry {
    ulong key;        // (cast(ulong)ruleId << 32) | cast(ulong)pos
    MemoStatus status;
    int endPos;
    int astNode;
    ulong subHash;
}

struct MemoTable {
    MemoEntry[MEMO_CAP] slots;
    uint hits;
    uint misses;
    uint stores;
    uint collisions;
}

void memoReset(MemoTable* mt) {
    for (int i = 0; i < MEMO_CAP; i++) {
        mt.slots[i].status = MemoStatus.EMPTY;
    }
    mt.hits = 0;
    mt.misses = 0;
    mt.stores = 0;
    mt.collisions = 0;
}

private uint hashKey(ulong k) {
    ulong h = k * 0x9e3779b97f4a7c15UL;
    h ^= h >> 30;
    h *= 0xbf58476d1ce4e5b9UL;
    return cast(uint)(h ^ (h >> 31)) & MEMO_MASK;
}

const(MemoEntry)* memoLookup(MemoTable* mt, ushort ruleId, int pos) {
    ulong k = (cast(ulong)ruleId << 32) | cast(ulong)cast(uint)pos;
    uint idx = hashKey(k);
    for (uint probe = 0; probe < 64; probe++) {
        uint s = (idx + probe) & MEMO_MASK;
        if (mt.slots[s].status == MemoStatus.EMPTY) {
            mt.misses++;
            return null;
        }
        if (mt.slots[s].key == k) {
            mt.hits++;
            return &mt.slots[s];
        }
        mt.collisions++;
    }
    mt.misses++;
    return null;
}

void memoStore(MemoTable* mt, ushort ruleId, int pos, MemoStatus st, int endPos, int astNode, ulong subHash) {
    ulong k = (cast(ulong)ruleId << 32) | cast(ulong)cast(uint)pos;
    uint idx = hashKey(k);
    for (uint probe = 0; probe < 64; probe++) {
        uint s = (idx + probe) & MEMO_MASK;
        if (mt.slots[s].status == MemoStatus.EMPTY || mt.slots[s].key == k) {
            mt.slots[s] = MemoEntry(k, st, endPos, astNode, subHash);
            mt.stores++;
            return;
        }
    }
    // Fallback overwrite at primary slot if probe window saturated
    mt.slots[idx] = MemoEntry(k, st, endPos, astNode, subHash);
    mt.stores++;
}
