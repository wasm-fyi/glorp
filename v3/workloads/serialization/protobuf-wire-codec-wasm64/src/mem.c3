module mem;

const usz ARENA_CAPACITY = 4 * 1024 * 1024;

char[ARENA_CAPACITY] g_arena_buf;
usz g_arena_pos = 0;

fn void* memcpy(void* dst, void* src, usz n) @export("memcpy") {
    char* d = (char*)dst;
    char* s = (char*)src;
    for (usz i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

fn void* memmove(void* dst, void* src, usz n) @export("memmove") {
    char* d = (char*)dst;
    char* s = (char*)src;
    if (d < s) {
        for (usz i = 0; i < n; i++) {
            d[i] = s[i];
        }
    } else if (d > s) {
        for (usz i = n; i > 0; i--) {
            d[i - 1] = s[i - 1];
        }
    }
    return dst;
}

fn void* memset(void* dst, int val, usz n) @export("memset") {
    char* d = (char*)dst;
    char c = (char)val;
    for (usz i = 0; i < n; i++) {
        d[i] = c;
    }
    return dst;
}

fn bool bytes_equal(char* a, char* b, usz n) {
    for (usz i = 0; i < n; i++) {
        if (a[i] != b[i]) return false;
    }
    return true;
}

fn void arena_reset() {
    g_arena_pos = 0;
}

fn usz arena_used() {
    return g_arena_pos;
}

fn void* arena_alloc(usz size, usz align) {
    usz mask = align - 1;
    usz aligned = (g_arena_pos + mask) & ~mask;
    if (aligned + size > ARENA_CAPACITY) {
        return null;
    }
    void* ptr = &g_arena_buf[aligned];
    g_arena_pos = aligned + size;
    return ptr;
}

fn void* arena_calloc(usz size, usz align) {
    void* ptr = arena_alloc(size, align);
    if (ptr != null) {
        memset(ptr, 0, size);
    }
    return ptr;
}

fn char* arena_copy_bytes(char* src, usz len) {
    if (len == 0) return &g_arena_buf[0];
    char* dst = (char*)arena_alloc(len, 1);
    if (dst == null) return null;
    memcpy(dst, src, len);
    return dst;
}

fn ulong fnv1a_mix_bytes(ulong h, char* data, usz len) {
    for (usz i = 0; i < len; i++) {
        h ^= (ulong)(char)data[i];
        h *= 0x100000001b3;
    }
    return h;
}

fn ulong fnv1a_mix_u64(ulong h, ulong v) {
    h ^= v;
    h *= 0x100000001b3;
    h ^= h >> 33;
    h *= 0xff51afd7ed558ccd;
    h ^= h >> 33;
    return h;
}
