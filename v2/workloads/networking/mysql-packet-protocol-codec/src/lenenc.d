module lenenc;

@nogc nothrow:

enum MysqlCap : uint {
    LONG_PASSWORD     = 0x00000001u,
    PROTOCOL_41       = 0x00000200u,
    SECURE_CONNECTION = 0x00008000u,
    PLUGIN_AUTH       = 0x00080000u,
    DEPRECATE_EOF     = 0x01000000u,
    SESSION_TRACK     = 0x00800000u,
    ZSTD_COMPRESSION  = 0x04000000u,
}

enum MysqlFieldType : ubyte {
    DECIMAL    = 0x00,
    TINY       = 0x01,
    SHORT      = 0x02,
    LONG       = 0x03,
    FLOAT      = 0x04,
    DOUBLE     = 0x05,
    NULL_T     = 0x06,
    TIMESTAMP  = 0x07,
    LONGLONG   = 0x08,
    DATETIME   = 0x0C,
    VARCHAR    = 0x0F,
    VAR_STRING = 0xFD,
    STRING     = 0xFE,
}

struct Cursor {
@nogc nothrow:
    const(ubyte)* ptr;
    size_t len;
    size_t pos;

    bool has(size_t n) const {
        return pos + n <= len;
    }

    ubyte readU8() {
        return ptr[pos++];
    }

    ushort readU16() {
        ushort v = cast(ushort)(ptr[pos] | (cast(ushort)ptr[pos + 1] << 8));
        pos += 2;
        return v;
    }

    uint readU24() {
        uint v = cast(uint)ptr[pos] |
                 (cast(uint)ptr[pos + 1] << 8) |
                 (cast(uint)ptr[pos + 2] << 16);
        pos += 3;
        return v;
    }

    uint readU32() {
        uint v = cast(uint)ptr[pos] |
                 (cast(uint)ptr[pos + 1] << 8) |
                 (cast(uint)ptr[pos + 2] << 16) |
                 (cast(uint)ptr[pos + 3] << 24);
        pos += 4;
        return v;
    }

    ulong readU64() {
        ulong lo = readU32();
        ulong hi = readU32();
        return lo | (hi << 32);
    }

    bool readLenEncInt(ulong* outVal, bool* isNull) {
        *isNull = false;
        if (!has(1)) return false;
        ubyte first = readU8();
        if (first < 0xFB) {
            *outVal = first;
            return true;
        }
        if (first == 0xFB) {
            *isNull = true;
            *outVal = 0;
            return true;
        }
        if (first == 0xFC) {
            if (!has(2)) return false;
            *outVal = readU16();
            return true;
        }
        if (first == 0xFD) {
            if (!has(3)) return false;
            *outVal = readU24();
            return true;
        }
        if (first == 0xFE) {
            if (!has(8)) return false;
            *outVal = readU64();
            return true;
        }
        return false; // 0xFF ERR marker
    }

    bool readLenEncStr(const(ubyte)** outPtr, size_t* outLen, bool* isNull) {
        ulong slen = 0;
        if (!readLenEncInt(&slen, isNull)) return false;
        if (*isNull) {
            *outPtr = null;
            *outLen = 0;
            return true;
        }
        if (!has(cast(size_t)slen)) return false;
        *outPtr = ptr + pos;
        *outLen = cast(size_t)slen;
        pos += cast(size_t)slen;
        return true;
    }

    bool readNulStr(const(ubyte)** outPtr, size_t* outLen) {
        size_t start = pos;
        while (pos < len && ptr[pos] != 0) {
            pos += 1;
        }
        if (pos >= len) return false;
        *outPtr = ptr + start;
        *outLen = pos - start;
        pos += 1; // consume NUL
        return true;
    }
}

size_t writeU16LE(ubyte* dst, ushort v) {
    dst[0] = cast(ubyte)(v & 0xFFu);
    dst[1] = cast(ubyte)(v >> 8);
    return 2;
}

size_t writeU24LE(ubyte* dst, uint v) {
    dst[0] = cast(ubyte)(v & 0xFFu);
    dst[1] = cast(ubyte)((v >> 8) & 0xFFu);
    dst[2] = cast(ubyte)((v >> 16) & 0xFFu);
    return 3;
}

size_t writeU32LE(ubyte* dst, uint v) {
    dst[0] = cast(ubyte)(v & 0xFFu);
    dst[1] = cast(ubyte)((v >> 8) & 0xFFu);
    dst[2] = cast(ubyte)((v >> 16) & 0xFFu);
    dst[3] = cast(ubyte)((v >> 24) & 0xFFu);
    return 4;
}

size_t writeU64LE(ubyte* dst, ulong v) {
    writeU32LE(dst, cast(uint)v);
    writeU32LE(dst + 4, cast(uint)(v >> 32));
    return 8;
}

size_t writeLenEncInt(ubyte* dst, ulong v) {
    if (v < 251) {
        dst[0] = cast(ubyte)v;
        return 1;
    } else if (v < 65536) {
        dst[0] = 0xFC;
        writeU16LE(dst + 1, cast(ushort)v);
        return 3;
    } else if (v < (1UL << 24)) {
        dst[0] = 0xFD;
        writeU24LE(dst + 1, cast(uint)v);
        return 4;
    } else {
        dst[0] = 0xFE;
        writeU64LE(dst + 1, v);
        return 9;
    }
}

size_t writeLenEncBytes(ubyte* dst, const(ubyte)* src, size_t len) {
    size_t n = writeLenEncInt(dst, len);
    for (size_t i = 0; i < len; ++i) {
        dst[n + i] = src[i];
    }
    return n + len;
}
