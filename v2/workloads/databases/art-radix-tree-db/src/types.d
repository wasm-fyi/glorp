module types;

extern(C) @nogc nothrow {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void* glorp_calloc(size_t nmemb, size_t size);
    void glorp_free(void* ptr);
    void* memcpy(void* dst, const(void)* src, size_t n);
    void* memmove(void* dst, const(void)* src, size_t n);
    void* memset(void* dst, int c, size_t n);
}

enum ubyte NODE_LEAF = 0;
enum ubyte NODE_4    = 1;
enum ubyte NODE_16   = 2;
enum ubyte NODE_48   = 3;
enum ubyte NODE_256  = 4;

enum size_t MAX_PREFIX_LEN = 12;
enum ubyte EMPTY_MARKER = 48;

struct ArtHeader {
    ubyte kind;
    ubyte count;
    ushort prefixLen;
    ubyte[MAX_PREFIX_LEN] prefix;
}

struct ArtLeaf {
    ubyte kind;
    ubyte keyLen;
    ushort flags;
    ulong value;
    uint versionId;
    uint checksum;
    ubyte[40] key; // supports keys up to 40 bytes inline
}

struct ArtNode4 {
    ArtHeader hdr;
    ubyte[4] keys;
    ArtHeader*[4] children;
}

struct ArtNode16 {
    ArtHeader hdr;
    ubyte[16] keys;
    ArtHeader*[16] children;
}

struct ArtNode48 {
    ArtHeader hdr;
    ubyte[256] childIndex;
    ArtHeader*[48] children;
}

struct ArtNode256 {
    ArtHeader hdr;
    ArtHeader*[256] children;
}

struct ArtStats {
    uint numLeaves;
    uint numNode4;
    uint numNode16;
    uint numNode48;
    uint numNode256;
    uint promotions;
    uint demotions;
    uint prefixSplits;
    uint prefixCollapses;
    uint simdProbes;
}

struct ArtTree {
    ArtHeader* root;
    ArtStats stats;
}

@nogc nothrow pure:

uint minU32(uint a, uint b) {
    return a < b ? a : b;
}

int compareKeyBytes(const(ubyte)* a, uint aLen, const(ubyte)* b, uint bLen) {
    uint m = minU32(aLen, bLen);
    for (uint i = 0; i < m; i++) {
        if (a[i] != b[i]) return a[i] < b[i] ? -1 : 1;
    }
    if (aLen == bLen) return 0;
    return aLen < bLen ? -1 : 1;
}

ulong fnv1a64Update(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

ulong splitmix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

void writeU32BE(ubyte* dst, uint v) {
    dst[0] = cast(ubyte)(v >> 24);
    dst[1] = cast(ubyte)(v >> 16);
    dst[2] = cast(ubyte)(v >> 8);
    dst[3] = cast(ubyte)(v);
}

void writeU64BE(ubyte* dst, ulong v) {
    dst[0] = cast(ubyte)(v >> 56);
    dst[1] = cast(ubyte)(v >> 48);
    dst[2] = cast(ubyte)(v >> 40);
    dst[3] = cast(ubyte)(v >> 32);
    dst[4] = cast(ubyte)(v >> 24);
    dst[5] = cast(ubyte)(v >> 16);
    dst[6] = cast(ubyte)(v >> 8);
    dst[7] = cast(ubyte)(v);
}
