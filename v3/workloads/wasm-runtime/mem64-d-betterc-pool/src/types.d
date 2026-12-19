module types;

extern (C) nothrow @nogc:
void glorp_heap_reset();
void* glorp_malloc(size_t size);
void glorp_free(void* ptr);
ulong XXH64(const(void)* input, size_t length, ulong seed);

enum Color : ubyte {
    Black = 0,
    Red = 1,
}

struct IntervalNode {
    ulong start;      // 64-bit simulated virtual start address
    ulong end;        // 64-bit simulated virtual end address (exclusive)
    ulong maxEnd;     // augmented subtree max(end)
    IntervalNode* left;
    IntervalNode* right;
    IntervalNode* parent;
    uint flags;
    uint arenaId;
    Color color;
    ubyte inUse;
    ushort sizeClass;
}

struct FreeSpan {
    ulong start;
    ulong end;
    FreeSpan* next;
}

struct PoolStats {
    ulong slabAllocs;
    ulong slabFrees;
    ulong activeObjects;
    ulong peakBytes;
    ulong liveBytes;
    ulong rotations;
    ulong overlapsFound;
    ulong splits;
    ulong coalesces;
}

ulong mix64(ulong h, ulong v) nothrow @nogc {
    return (h ^ v) * 1099511628211UL;
}

ulong splitmix64(ref ulong state) nothrow @nogc {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}
