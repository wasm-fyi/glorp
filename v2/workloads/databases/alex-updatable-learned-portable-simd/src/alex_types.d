module alex_types;

extern (C) {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void glorp_free(void* ptr);
    void* memcpy(void* dst, const void* src, size_t n);
    void* memmove(void* dst, const void* src, size_t n);
    void* memset(void* dst, int c, size_t n);
    ulong XXH64(const void* input, size_t length, ulong seed);
    int simd_scan_keys_8(const long* keys, const ulong* bitmap, int start, int cap, long target);
    ulong alex_bitmap_digest(const ulong* bm_ptr, int n_words);
}

enum double INIT_DENSITY = 0.70;
enum double MAX_DENSITY = 0.80;
enum double MIN_DENSITY = 0.45;
enum int MAX_NODE_KEYS = 2048;
enum int MAX_FANOUT = 256;
enum int MAX_TREE_DEPTH = 16;

struct AlexStats {
    ulong num_inserts;
    ulong num_lookups;
    ulong num_range_scans;
    ulong num_expansions;
    ulong num_sideways_splits;
    ulong num_downwards_splits;
    ulong num_model_expands;
    ulong total_shifts;
    ulong total_exp_iters;
}
