module arena;

const usz ARENA_CAP = 2 * 1024 * 1024;
char[ARENA_CAP] g_arena;
usz g_offset = 0;

fn void reset() {
    g_offset = 0;
}

fn usz save() {
    return g_offset;
}

fn void restore(usz mark) {
    g_offset = mark;
}

fn void* alloc(usz bytes) {
    usz aligned = (g_offset + 7) & ~(usz)7;
    if (aligned + bytes > ARENA_CAP) {
        return null;
    }
    void* ptr = &g_arena[aligned];
    g_offset = aligned + bytes;
    return ptr;
}

fn uint* alloc_limbs(uint count) {
    if (count == 0) count = 1;
    uint* p = (uint*)alloc((usz)count * 4);
    if (p != null) {
        for (uint i = 0; i < count; i++) {
            p[i] = 0;
        }
    }
    return p;
}

fn uint* alloc_raw_limbs(uint count) {
    if (count == 0) count = 1;
    return (uint*)alloc((usz)count * 4);
}
