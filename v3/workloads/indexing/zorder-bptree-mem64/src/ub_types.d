module ub_types;

extern (C) nothrow @nogc {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void* memcpy(void* dst, const(void)* src, size_t n);
    void* memset(void* dst, int c, size_t n);
    ulong XXH64(const(void)* input, size_t length, ulong seed);
}

pragma(inline, true)
void* ubCalloc(size_t nmemb, size_t size) nothrow @nogc {
    size_t total = nmemb * size;
    void* p = glorp_malloc(total);
    if (p !is null) memset(p, 0, total);
    return p;
}

enum uint MAX_DIMS = 8;
enum uint MAX_WORDS = 3; // Up to 192 bits per Z-address (e.g., 8D * 24b, 6D * 32b, 4D * 32b)

// MSB-first 192-bit Z-address: w[0] holds highest bits, w[2] holds lowest bits.
struct ZAddr {
    ulong[MAX_WORDS] w;
}

struct PointND {
    uint[MAX_DIMS] c;
    ulong payload;
}

struct BoxND {
    uint[MAX_DIMS] lo;
    uint[MAX_DIMS] hi;
}

struct UBStats {
    ulong inserts;
    ulong updates;
    ulong deletes;
    ulong leaf_splits;
    ulong internal_splits;
    ulong range_queries;
    ulong range_hits;
    ulong zregion_jumps;
    ulong leaves_visited;
    ulong leaves_skipped;
    ulong simd_box_checks;
}

pragma(inline, true)
ulong splitmix64(ref ulong state) nothrow @nogc {
    state += 0x9E3779B97F4A7C15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
    return z ^ (z >> 31);
}
