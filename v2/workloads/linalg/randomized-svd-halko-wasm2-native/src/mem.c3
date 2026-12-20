module mem;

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
        for (usz i = 0; i < n; i++) d[i] = s[i];
    } else if (d > s) {
        for (usz i = n; i > 0; i--) d[i - 1] = s[i - 1];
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

const usz ARENA_CAP = 512 * 1024;
char[ARENA_CAP] g_arena @align(16);
usz g_arena_off = 0;

fn void arena_reset() {
    g_arena_off = 0;
}

fn usz arena_mark() {
    return g_arena_off;
}

fn void arena_restore(usz mark) {
    g_arena_off = mark;
}

fn double* alloc_doubles(usz count) {
    usz aligned = (g_arena_off + 7) & ~((usz)7);
    double* ptr = (double*)&g_arena[aligned];
    g_arena_off = aligned + count * 8;
    for (usz i = 0; i < count; i++) ptr[i] = 0.0;
    return ptr;
}

fn usz* alloc_indices(usz count) {
    usz aligned = (g_arena_off + 7) & ~((usz)7);
    usz* ptr = (usz*)&g_arena[aligned];
    g_arena_off = aligned + count * 8;
    for (usz i = 0; i < count; i++) ptr[i] = 0;
    return ptr;
}
