module mem;

const usz ARENA_CAP = 512 * 1024;
char[ARENA_CAP] g_arena;
usz g_pos = 0;

fn void* memcpy(void* dst, void* src, usz n) @export("memcpy") {
    char* d = (char*)dst;
    char* s = (char*)src;
    for (usz i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

fn void* memmove(void* dst, void* src, usz n) @export("memmove") {
    char* d = (char*)dst;
    char* s = (char*)src;
    if (d < s) {
        for (usz i = 0; i < n; i++) d[i] = s[i];
    } else if (d > s) {
        for (usz i = n; i > 0; i--) d[i - 1] = s[i - 1];
    }
    return dst;
}

fn void* memset(void* dst, int val, usz n) @export("memset") {
    char* d = (char*)dst;
    char c = (char)val;
    for (usz i = 0; i < n; i++) d[i] = c;
    return dst;
}

fn void arena_reset() {
    g_pos = 0;
}

fn void* arena_alloc(usz size, usz align) {
    usz mask = align - 1;
    usz aligned = (g_pos + mask) & ~mask;
    if (aligned + size > ARENA_CAP) return null;
    void* p = &g_arena[aligned];
    g_pos = aligned + size;
    return p;
}

fn ulong fnv1a_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xff;
        h *= 1099511628211;
    }
    return h;
}

fn ulong fnv1a_bytes(ulong h, char* data, usz len) {
    for (usz i = 0; i < len; i++) {
        h ^= (ulong)(char)data[i];
        h *= 1099511628211;
    }
    return h;
}
