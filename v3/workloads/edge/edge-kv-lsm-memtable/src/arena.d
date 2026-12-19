module arena;

@nogc nothrow:

struct KeyVal {
    ulong keyOff;
    uint keyLen;
    ulong valOff;
    uint valLen;
    ulong seqno;
    bool tombstone;
}

struct ByteArena64 {
    @nogc nothrow:
    ubyte* ptr;
    ulong cap;
    ulong used;

    void init(ubyte* buf, ulong capacity) {
        ptr = buf;
        cap = capacity;
        used = 0;
    }

    void reset() {
        used = 0;
    }

    ulong allocCopy(const(ubyte)[] data) {
        if (used + data.length > cap) {
            return ulong.max;
        }
        ulong off = used;
        for (size_t i = 0; i < data.length; i++) {
            ptr[off + i] = data[i];
        }
        used += data.length;
        return off;
    }

    ulong allocZero(ulong n) {
        if (used + n > cap) return ulong.max;
        ulong off = used;
        for (ulong i = 0; i < n; i++) ptr[off + i] = 0;
        used += n;
        return off;
    }

    const(ubyte)[] slice(ulong off, uint len) const {
        return ptr[off .. off + len];
    }
}

int compareBytes(const(ubyte)[] a, const(ubyte)[] b) {
    size_t n = a.length < b.length ? a.length : b.length;
    for (size_t i = 0; i < n; i++) {
        if (a[i] != b[i]) return a[i] < b[i] ? -1 : 1;
    }
    if (a.length == b.length) return 0;
    return a.length < b.length ? -1 : 1;
}

ulong hashBytes64(const(ubyte)[] data, ulong seed) {
    ulong h = 0x9e3779b97f4a7c15UL ^ seed;
    foreach (b; data) {
        h ^= cast(ulong)b;
        h *= 0xbf58476d1ce4e5b9UL;
        h ^= h >> 31;
    }
    h *= 0x94d049bb133111ebUL;
    h ^= h >> 32;
    return h;
}

uint crc32Simple(const(ubyte)[] data) {
    uint h = 0x811c9dc5u;
    foreach (b; data) {
        h ^= b;
        h *= 0x01000193u;
    }
    return h;
}

struct XorShift64 {
    @nogc nothrow:
    ulong state = 0x20261218_7744AABBUL;

    void reset(ulong seed) {
        state = seed == 0 ? 0x9e3779b97f4a7c15UL : seed;
    }

    ulong next() {
        ulong x = state;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        state = x;
        return x;
    }
}
