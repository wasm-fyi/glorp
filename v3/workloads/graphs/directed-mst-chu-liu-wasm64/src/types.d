module types;

import core.volatile : volatileStore;

@nogc nothrow:

extern(C) void* memset(void* dst, int val, size_t n) {
    ubyte* p = cast(ubyte*)dst;
    ubyte b = cast(ubyte)val;
    for (size_t i = 0; i < n; ++i) {
        volatileStore(p + i, b);
    }
    return dst;
}

enum int MAX_V = 4096;
enum int MAX_E = 32768;
enum int MAX_NODES = MAX_V * 2;
enum int MAX_CYCLES = MAX_V * 2;

struct DirEdge {
    int u;
    int v;
    long w;
}

struct SkewNode {
    int u;
    int v;
    long key;
    long lazyShift;
    int origEdge;
    int left;
    int right;
}

struct ContractStep {
    int rep;
    int chosenEdge;
    int cycleStart;
    int cycleLen;
}

struct ArbResult {
    long totalWeight;
    int cyclesContracted;
    int heapMerges;
    int reachableCount;
    bool verified;
    ulong treeDigest;
}

ulong splitmix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

ulong fnvInit() {
    return 14695981039346656037UL;
}

ulong fnvMix(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}
