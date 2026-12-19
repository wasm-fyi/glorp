module arena;

struct Arena {
    private static __gshared align(16) ubyte[32 * 1024 * 1024] buf;
    size_t offset = 0;

    void reset() @nogc nothrow {
        offset = 0;
    }

    T[] allocSlice(T)(size_t count) @nogc nothrow {
        size_t align_mask = T.alignof > 16 ? T.alignof - 1 : 15;
        size_t start = (offset + align_mask) & ~align_mask;
        size_t bytes = count * T.sizeof;
        if (start + bytes > buf.length) {
            return null;
        }
        offset = start + bytes;
        return (cast(T*)(buf.ptr + start))[0 .. count];
    }

    T[] allocZeroed(T)(size_t count) @nogc nothrow {
        auto s = allocSlice!T(count);
        if (s is null) return null;
        auto raw = cast(ubyte*)s.ptr;
        size_t bytes = count * T.sizeof;
        for (size_t i = 0; i < bytes; i++) raw[i] = 0;
        return s;
    }
}
