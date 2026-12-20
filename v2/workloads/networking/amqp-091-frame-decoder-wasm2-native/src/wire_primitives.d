module wire_primitives;

extern(C) @nogc nothrow:

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memmove(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    if (d < s) {
        for (size_t i = 0; i < n; i++) d[i] = s[i];
    } else if (d > s) {
        for (size_t i = n; i > 0; i--) d[i - 1] = s[i - 1];
    }
    return dst;
}

void* memset(void* dst, int c, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

ushort read_u16_be(const(ubyte)* p) {
    return cast(ushort)((cast(ushort)p[0] << 8) | cast(ushort)p[1]);
}

uint read_u32_be(const(ubyte)* p) {
    return (cast(uint)p[0] << 24) | (cast(uint)p[1] << 16) |
           (cast(uint)p[2] << 8) | cast(uint)p[3];
}

ulong read_u64_be(const(ubyte)* p) {
    return (cast(ulong)read_u32_be(p) << 32) | cast(ulong)read_u32_be(p + 4);
}

void write_u16_be(ubyte* p, ushort v) {
    p[0] = cast(ubyte)(v >> 8);
    p[1] = cast(ubyte)(v & 0xFF);
}

void write_u32_be(ubyte* p, uint v) {
    p[0] = cast(ubyte)(v >> 24);
    p[1] = cast(ubyte)((v >> 16) & 0xFF);
    p[2] = cast(ubyte)((v >> 8) & 0xFF);
    p[3] = cast(ubyte)(v & 0xFF);
}

void write_u64_be(ubyte* p, ulong v) {
    write_u32_be(p, cast(uint)(v >> 32));
    write_u32_be(p + 4, cast(uint)(v & 0xFFFFFFFFu));
}

ulong fnv1a64_bytes(ulong h, const(ubyte)* data, size_t len) {
    for (size_t i = 0; i < len; i++) {
        h ^= cast(ulong)data[i];
        h *= 1099511628211UL;
    }
    return h;
}

ulong fnv1a64_u64(ulong h, ulong v) {
    for (int s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}
