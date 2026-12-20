module orc_types;

extern (C) @nogc nothrow {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void glorp_free(void* ptr);
    void* memcpy(void* dst, const(void)* src, size_t n);
    void* memset(void* dst, int c, size_t n);

    int LZ4_compress_default(const(char)* src, char* dst, int srcSize, int dstCapacity);
    int LZ4_decompress_safe(const(char)* src, char* dst, int compressedSize, int dstCapacity);
    ulong XXH64(const(void)* input, size_t length, ulong seed);
}

enum CompressionKind : uint {
    NONE = 0,
    ZLIB = 1,
    SNAPPY = 2,
    LZO = 3,
    LZ4 = 4,
    ZSTD = 5,
}

enum StreamKind : uint {
    PRESENT = 0,
    DATA = 1,
    LENGTH = 2,
    DICTIONARY_DATA = 3,
    DICTIONARY_COUNT = 4,
    SECONDARY = 5,
    ROW_INDEX = 6,
    BLOOM_FILTER = 7,
    BLOOM_FILTER_UTF8 = 16,
}

enum ColumnEncodingKind : uint {
    DIRECT = 0,
    DICTIONARY = 1,
    DIRECT_V2 = 2,
    DICTIONARY_V2 = 3,
}

enum TypeKind : uint {
    BOOLEAN = 0,
    BYTE = 1,
    SHORT = 2,
    INT = 3,
    LONG = 4,
    FLOAT = 5,
    DOUBLE = 6,
    STRING = 7,
    STRUCT = 12,
}

/// Arena-backed growable byte buffer (pure, reset via glorp_heap_reset)
struct ByteBuf {
    ubyte* ptr;
    size_t len;
    size_t cap;

@nogc nothrow:
    void initCap(size_t initial) {
        size_t c = initial < 64 ? 64 : initial;
        ptr = cast(ubyte*) glorp_malloc(c);
        len = 0;
        cap = c;
    }

    void reset() {
        len = 0;
    }

    void ensure(size_t extra) {
        if (len + extra <= cap) return;
        size_t newCap = cap == 0 ? 128 : cap * 2;
        while (newCap < len + extra) newCap *= 2;
        ubyte* np = cast(ubyte*) glorp_malloc(newCap);
        if (ptr !is null && len > 0) {
            memcpy(np, ptr, len);
        }
        ptr = np;
        cap = newCap;
    }

    void putByte(ubyte b) {
        ensure(1);
        ptr[len++] = b;
    }

    void putBytes(const(ubyte)* src, size_t n) {
        if (n == 0) return;
        ensure(n);
        memcpy(ptr + len, src, n);
        len += n;
    }

    void putU64LE(ulong v) {
        ensure(8);
        ptr[len + 0] = cast(ubyte)(v & 0xFF);
        ptr[len + 1] = cast(ubyte)((v >> 8) & 0xFF);
        ptr[len + 2] = cast(ubyte)((v >> 16) & 0xFF);
        ptr[len + 3] = cast(ubyte)((v >> 24) & 0xFF);
        ptr[len + 4] = cast(ubyte)((v >> 32) & 0xFF);
        ptr[len + 5] = cast(ubyte)((v >> 40) & 0xFF);
        ptr[len + 6] = cast(ubyte)((v >> 48) & 0xFF);
        ptr[len + 7] = cast(ubyte)((v >> 56) & 0xFF);
        len += 8;
    }

    void putDoubleLE(double d) {
        ulong bits = *cast(ulong*)&d;
        putU64LE(bits);
    }
}

/// ORC ColumnStatistics (supports int/long, double, string, boolean)
struct ColumnStats {
    ulong numberOfValues;
    bool hasNull;
    bool hasInt;
    long intMin;
    long intMax;
    long intSum;
    bool hasDouble;
    double dblMin;
    double dblMax;
    double dblSum;
    bool hasString;
    ulong strTotalLen;
    ubyte[16] strMin;
    ubyte strMinLen;
    ubyte[16] strMax;
    ubyte strMaxLen;
    bool hasBucket;
    ulong trueCount;

@nogc nothrow:
    void clear() {
        memset(&this, 0, ColumnStats.sizeof);
        intMin = long.max;
        intMax = long.min;
        dblMin = 1e300;
        dblMax = -1e300;
    }

    void addNull() {
        hasNull = true;
    }

    void addInt(long v) {
        hasInt = true;
        numberOfValues++;
        if (v < intMin) intMin = v;
        if (v > intMax) intMax = v;
        intSum += v;
    }

    void addDouble(double v) {
        hasDouble = true;
        numberOfValues++;
        if (v < dblMin) dblMin = v;
        if (v > dblMax) dblMax = v;
        dblSum += v;
    }

    void addBool(bool v) {
        hasBucket = true;
        numberOfValues++;
        if (v) trueCount++;
    }

    void addString(const(ubyte)* s, size_t n) {
        hasString = true;
        numberOfValues++;
        strTotalLen += n;
        size_t cpy = n > 16 ? 16 : n;
        if (numberOfValues == 1) {
            memcpy(strMin.ptr, s, cpy);
            strMinLen = cast(ubyte) cpy;
            memcpy(strMax.ptr, s, cpy);
            strMaxLen = cast(ubyte) cpy;
        } else {
            if (cmpBytes(s, cpy, strMin.ptr, strMinLen) < 0) {
                memcpy(strMin.ptr, s, cpy);
                strMinLen = cast(ubyte) cpy;
            }
            if (cmpBytes(s, cpy, strMax.ptr, strMaxLen) > 0) {
                memcpy(strMax.ptr, s, cpy);
                strMaxLen = cast(ubyte) cpy;
            }
        }
    }

    void merge(ref const ColumnStats other) {
        numberOfValues += other.numberOfValues;
        if (other.hasNull) hasNull = true;
        if (other.hasInt) {
            hasInt = true;
            if (other.intMin < intMin) intMin = other.intMin;
            if (other.intMax > intMax) intMax = other.intMax;
            intSum += other.intSum;
        }
        if (other.hasDouble) {
            hasDouble = true;
            if (other.dblMin < dblMin) dblMin = other.dblMin;
            if (other.dblMax > dblMax) dblMax = other.dblMax;
            dblSum += other.dblSum;
        }
        if (other.hasBucket) {
            hasBucket = true;
            trueCount += other.trueCount;
        }
        if (other.hasString) {
            if (!hasString) {
                hasString = true;
                strMin = other.strMin;
                strMinLen = other.strMinLen;
                strMax = other.strMax;
                strMaxLen = other.strMaxLen;
            } else {
                if (cmpBytes(other.strMin.ptr, other.strMinLen, strMin.ptr, strMinLen) < 0) {
                    strMin = other.strMin;
                    strMinLen = other.strMinLen;
                }
                if (cmpBytes(other.strMax.ptr, other.strMaxLen, strMax.ptr, strMaxLen) > 0) {
                    strMax = other.strMax;
                    strMaxLen = other.strMaxLen;
                }
            }
            strTotalLen += other.strTotalLen;
        }
    }
}

@nogc nothrow int cmpBytes(const(ubyte)* a, size_t alen, const(ubyte)* b, size_t blen) {
    size_t m = alen < blen ? alen : blen;
    for (size_t i = 0; i < m; i++) {
        if (a[i] != b[i]) return a[i] < b[i] ? -1 : 1;
    }
    if (alen == blen) return 0;
    return alen < blen ? -1 : 1;
}

/// Stripe directory entry using full 64-bit memory64 offsets
struct StripeInfo {
    ulong offset;
    ulong indexLength;
    ulong dataLength;
    ulong footerLength;
    ulong numberOfRows;
}

struct StreamDesc {
    uint kind;
    uint column;
    ulong length;
}

struct ColumnEncDesc {
    uint kind;
    uint dictionarySize;
}

@nogc nothrow pragma(inline, true) ulong fnvMix(ulong h, ulong v) {
    return (h ^ v) * 0x100000001b3UL;
}
