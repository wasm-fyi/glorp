module pg_wire;

import core.simd;
import ldc.intrinsics;

extern(C) @nogc nothrow {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void* memcpy(void* dst, const(void)* src, size_t n);
    void* memset(void* dst, int c, size_t n);
}

@nogc nothrow:

pragma(inline, true) ushort readU16BE(const(ubyte)* p) {
    return cast(ushort)((cast(uint)p[0] << 8) | cast(uint)p[1]);
}

pragma(inline, true) uint readU32BE(const(ubyte)* p) {
    return (cast(uint)p[0] << 24) | (cast(uint)p[1] << 16) | (cast(uint)p[2] << 8) | cast(uint)p[3];
}

pragma(inline, true) int readI32BE(const(ubyte)* p) {
    return cast(int)readU32BE(p);
}

pragma(inline, true) ulong readU64BE(const(ubyte)* p) {
    return (cast(ulong)readU32BE(p) << 32) | cast(ulong)readU32BE(p + 4);
}

pragma(inline, true) void writeU16BE(ubyte* p, ushort v) {
    p[0] = cast(ubyte)(v >> 8);
    p[1] = cast(ubyte)(v & 0xFF);
}

pragma(inline, true) void writeU32BE(ubyte* p, uint v) {
    p[0] = cast(ubyte)(v >> 24);
    p[1] = cast(ubyte)((v >> 16) & 0xFF);
    p[2] = cast(ubyte)((v >> 8) & 0xFF);
    p[3] = cast(ubyte)(v & 0xFF);
}

pragma(inline, true) void writeI32BE(ubyte* p, int v) {
    writeU32BE(p, cast(uint)v);
}

pragma(inline, true) void writeU64BE(ubyte* p, ulong v) {
    writeU32BE(p, cast(uint)(v >> 32));
    writeU32BE(p + 4, cast(uint)(v & 0xFFFFFFFFu));
}

/* Portable LDC SIMD128 NUL-byte scanner: checks 16 bytes at once using SWAR + ubyte16 load */
pragma(inline, false)
int simdFindNul(const(ubyte)* buf, size_t maxLen) {
    size_t i = 0;
    for (; i + 16 <= maxLen; i += 16) {
        ubyte16 v = *cast(const(ubyte16)*)(buf + i);
        // Zero-byte detection per lane using ubyte16 arithmetic:
        // ((v - 1) & ~v & 0x80) != 0 iff any byte == 0 (lowers to Wasm i8x16 ops!)
        ubyte16 ones = 1;
        ubyte16 hibit = 0x80;
        ubyte16 hasZero = (v - ones) & (~v) & hibit;
        ulong lo = (cast(ulong2)hasZero)[0];
        ulong hi = (cast(ulong2)hasZero)[1];
        if ((lo | hi) != 0) {
            if (lo != 0) {
                uint tz = cast(uint)llvm_cttz(lo, true) >> 3;
                return cast(int)(i + tz);
            } else {
                uint tz = cast(uint)llvm_cttz(hi, true) >> 3;
                return cast(int)(i + 8 + tz);
            }
        }
    }
    for (; i < maxLen; i++) {
        if (buf[i] == 0) return cast(int)i;
    }
    return -1;
}

/* SIMD128 bytewise XOR-fold checksum over column payloads */
pragma(inline, false)
ulong simdSumBytes(const(ubyte)* buf, size_t len) {
    ulong2 acc = 0;
    size_t i = 0;
    for (; i + 16 <= len; i += 16) {
        ulong2 v = *cast(const(ulong2)*)(buf + i);
        acc ^= v;
        acc = (acc << 1) | (acc >> 63);
    }
    ulong h = acc[0] ^ acc[1];
    for (; i < len; i++) {
        h ^= cast(ulong)buf[i];
        h *= 1099511628211UL;
    }
    return h;
}

struct PgWriter {
    @nogc nothrow:
    ubyte* buf;
    size_t cap;
    size_t pos;
    size_t frameStart;
    bool hasTag;
    bool err;

    void init(ubyte* b, size_t c) {
        buf = b;
        cap = c;
        pos = 0;
        frameStart = 0;
        hasTag = false;
        err = false;
    }

    void beginStartup() {
        frameStart = pos;
        hasTag = false;
        if (pos + 4 > cap) { err = true; return; }
        pos += 4;
    }

    void beginMessage(ubyte tag) {
        frameStart = pos;
        hasTag = true;
        if (pos + 5 > cap) { err = true; return; }
        buf[pos] = tag;
        pos += 5;
    }

    void endFrame() {
        if (err) return;
        size_t lenPos = hasTag ? (frameStart + 1) : frameStart;
        uint msgLen = cast(uint)(pos - lenPos);
        writeU32BE(buf + lenPos, msgLen);
    }

    void putU8(ubyte v) {
        if (err || pos + 1 > cap) { err = true; return; }
        buf[pos++] = v;
    }

    void putU16(ushort v) {
        if (err || pos + 2 > cap) { err = true; return; }
        writeU16BE(buf + pos, v);
        pos += 2;
    }

    void putI16(short v) {
        putU16(cast(ushort)v);
    }

    void putU32(uint v) {
        if (err || pos + 4 > cap) { err = true; return; }
        writeU32BE(buf + pos, v);
        pos += 4;
    }

    void putI32(int v) {
        putU32(cast(uint)v);
    }

    void putU64(ulong v) {
        if (err || pos + 8 > cap) { err = true; return; }
        writeU64BE(buf + pos, v);
        pos += 8;
    }

    void putBytes(const(ubyte)* src, size_t n) {
        if (err || pos + n > cap) { err = true; return; }
        if (n > 0) {
            memcpy(buf + pos, src, n);
            pos += n;
        }
    }

    void putCStr(const(char)* s, size_t len) {
        if (err || pos + len + 1 > cap) { err = true; return; }
        if (len > 0) memcpy(buf + pos, s, len);
        buf[pos + len] = 0;
        pos += len + 1;
    }
}

struct PgFrameView {
    ubyte tag;
    const(ubyte)* payload;
    size_t payloadLen;
    size_t nextOffset;
    bool valid;
}

bool readPgFrame(const(ubyte)* buf, size_t totalLen, size_t offset, bool startup, PgFrameView* outView) {
    outView.valid = false;
    if (startup) {
        if (offset + 4 > totalLen) return false;
        int len = readI32BE(buf + offset);
        if (len < 4 || offset + cast(size_t)len > totalLen) return false;
        outView.tag = 0;
        outView.payload = buf + offset + 4;
        outView.payloadLen = cast(size_t)(len - 4);
        outView.nextOffset = offset + cast(size_t)len;
        outView.valid = true;
        return true;
    } else {
        if (offset + 5 > totalLen) return false;
        ubyte tag = buf[offset];
        int len = readI32BE(buf + offset + 1);
        if (len < 4 || offset + 1 + cast(size_t)len > totalLen) return false;
        outView.tag = tag;
        outView.payload = buf + offset + 5;
        outView.payloadLen = cast(size_t)(len - 4);
        outView.nextOffset = offset + 1 + cast(size_t)len;
        outView.valid = true;
        return true;
    }
}
