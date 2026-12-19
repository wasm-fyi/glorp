module ef_types;

extern (C) @nogc nothrow {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void* glorp_calloc(size_t nmemb, size_t size);
    void glorp_free(void* ptr);
    void* memcpy(void* dst, const(void)* src, size_t n);
    void* memset(void* dst, int c, size_t n);

    ulong XXH64(const(void)* input, size_t length, ulong seed);

    // Wasm 3.0 try_table/throw validation guards in memory64 (from ef_exn64.wat)
    ulong ef_validate_monotone_exn(const(ulong)* seq, ulong n, ulong universe);
    ulong ef_checked_access_exn(ulong idx, ulong n);
}

@nogc nothrow:

enum ulong SELECT_QUANTUM = 256;
enum ulong RANK_SUPERBLOCK = 512; // 8 x 64-bit words

struct EliasFano {
    ulong n;
    ulong universe;
    uint l;             // number of lower bits per element (0..63)
    ulong lower_mask;   // (1ULL << l) - 1

    // Lower-bits tightly packed array (n * l bits)
    ulong* lower_words;
    ulong lower_num_words;

    // Upper-bits unary bitvector H (n + (universe >> l) + 2 bits)
    ulong* upper_words;
    ulong upper_num_bits;
    ulong upper_num_words;

    // Select-1 directory: exact bit position of every SELECT_QUANTUM-th '1' bit
    ulong* select1_samples;
    ulong select1_count;

    // Select-0 directory: exact bit position of every SELECT_QUANTUM-th '0' bit
    ulong* select0_samples;
    ulong select0_count;

    // Rank-1 directory: cumulative count of '1' bits before each 512-bit superblock
    ulong* rank1_super;
    ulong rank1_count;
}
