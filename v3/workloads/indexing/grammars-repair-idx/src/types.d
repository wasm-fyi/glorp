module types;

extern (C) {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void* glorp_calloc(size_t nmemb, size_t size);
    void glorp_free(void* ptr);
    ulong XXH64(const(void)* input, size_t length, ulong seed);
    uint simd_verify_eq(const(ubyte)* a, const(ubyte)* b, size_t len);
    ulong simd_count_byte(const(ubyte)* buf, size_t len, ubyte target);
}

struct SLPRule {
    int left;     // -1 for terminal
    int right;    // -1 for terminal
    ulong len;    // expansion length
    uint height;  // tree height
    uint hash32;  // 32-bit FNV/rolling rule signature
    ulong countA; // precomputed count of target byte '{' (or 'A') for fast rank
}

struct SLPGrammar {
    SLPRule* rules;
    int numRules;
    int capacity;
    int rootSym;
    int reducedCount;
}

pragma(inline, true)
ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15UL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}
