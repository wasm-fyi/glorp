module ehash_types;

extern (C) nothrow @nogc {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void* glorp_calloc(size_t nmemb, size_t size);
    void* glorp_realloc(void* ptr, size_t size);
    void glorp_free(void* ptr);
    void* memcpy(void* dst, const(void)* src, size_t n);
    void* memset(void* dst, int c, size_t n);
    ulong XXH64(const(void)* input, size_t length, ulong seed);
}

enum uint BUCKET_SLOTS = 240u;
enum uint INVALID_BUCKET = 0xFFFFFFFFu;

align(16) struct Bucket4K {
    uint local_depth;
    uint count;
    uint bucket_id;
    uint generation;
    ubyte[BUCKET_SLOTS] fp;     /* 0 = empty, 1..255 = fingerprint tag */
    ulong[BUCKET_SLOTS] keys;
    ulong[BUCKET_SLOTS] vals;
}

static assert(Bucket4K.sizeof == 4096);

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) nothrow @nogc {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

pragma(inline, true)
ulong splitmix64(ref ulong state) nothrow @nogc {
    state += 0x9E3779B97F4A7C15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
    return z ^ (z >> 31);
}
