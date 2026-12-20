module thrift_compact;

extern(C) @nogc nothrow:

// Minimal libc memory intrinsics in pure D (-betterC) for zero-import Wasm 1.0 MVP
void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memset(void* dst, int c, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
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

// Apache Thrift Compact Protocol (TCompactProtocol) Type IDs
enum ubyte CT_STOP          = 0;
enum ubyte CT_BOOLEAN_TRUE  = 1;
enum ubyte CT_BOOLEAN_FALSE = 2;
enum ubyte CT_BYTE          = 3;
enum ubyte CT_I16           = 4;
enum ubyte CT_I32           = 5;
enum ubyte CT_I64           = 6;
enum ubyte CT_DOUBLE        = 7;
enum ubyte CT_BINARY        = 8;
enum ubyte CT_LIST          = 9;
enum ubyte CT_SET           = 10;
enum ubyte CT_MAP           = 11;
enum ubyte CT_STRUCT        = 12;

enum int THRIFT_MAX_DEPTH = 32;

// ZigZag encoding/decoding per Thrift Compact spec
uint zigzag32(int n) {
    return cast(uint)((n << 1) ^ (n >> 31));
}

int unzigzag32(uint u) {
    return cast(int)((u >> 1) ^ (0u - (u & 1u)));
}

ulong zigzag64(long n) {
    return cast(ulong)((n << 1) ^ (n >> 63));
}

long unzigzag64(ulong u) {
    return cast(long)((u >> 1) ^ (0UL - (u & 1UL)));
}

struct TCompactWriter {
    ubyte* buf;
    uint cap;
    uint pos;
    short[THRIFT_MAX_DEPTH] lastFieldStack;
    int depth;
    bool overflow;
}

void tcWriterInit(TCompactWriter* w, ubyte* buf, uint cap) {
    w.buf = buf;
    w.cap = cap;
    w.pos = 0;
    w.depth = 0;
    w.lastFieldStack[0] = 0;
    w.overflow = false;
}

void tcWriteByte(TCompactWriter* w, ubyte b) {
    if (w.pos >= w.cap) {
        w.overflow = true;
        return;
    }
    w.buf[w.pos++] = b;
}

void tcWriteVarint32(TCompactWriter* w, uint n) {
    while (n >= 0x80u) {
        tcWriteByte(w, cast(ubyte)((n & 0x7fu) | 0x80u));
        n >>= 7;
    }
    tcWriteByte(w, cast(ubyte)n);
}

void tcWriteVarint64(TCompactWriter* w, ulong n) {
    while (n >= 0x80UL) {
        tcWriteByte(w, cast(ubyte)((n & 0x7fUL) | 0x80UL));
        n >>= 7;
    }
    tcWriteByte(w, cast(ubyte)n);
}

void tcWriteI16(TCompactWriter* w, short v) {
    tcWriteVarint32(w, zigzag32(cast(int)v));
}

void tcWriteI32(TCompactWriter* w, int v) {
    tcWriteVarint32(w, zigzag32(v));
}

void tcWriteI64(TCompactWriter* w, long v) {
    tcWriteVarint64(w, zigzag64(v));
}

void tcWriteDouble(TCompactWriter* w, double v) {
    ulong bits = *cast(ulong*)&v;
    for (int i = 0; i < 8; i++) {
        tcWriteByte(w, cast(ubyte)((bits >> (i * 8)) & 0xffUL));
    }
}

void tcWriteBinary(TCompactWriter* w, const(ubyte)* data, uint len) {
    tcWriteVarint32(w, len);
    if (w.pos + len > w.cap) {
        w.overflow = true;
        return;
    }
    for (uint i = 0; i < len; i++) {
        w.buf[w.pos++] = data[i];
    }
}

void tcWriteStructBegin(TCompactWriter* w) {
    if (w.depth + 1 >= THRIFT_MAX_DEPTH) {
        w.overflow = true;
        return;
    }
    w.depth++;
    w.lastFieldStack[w.depth] = 0;
}

void tcWriteStructEnd(TCompactWriter* w) {
    tcWriteByte(w, CT_STOP);
    if (w.depth > 0) w.depth--;
}

void tcWriteFieldHeader(TCompactWriter* w, short fieldId, ubyte typeId) {
    short lastId = w.lastFieldStack[w.depth];
    int delta = cast(int)fieldId - cast(int)lastId;
    if (delta > 0 && delta <= 15) {
        tcWriteByte(w, cast(ubyte)((delta << 4) | (typeId & 0x0f)));
    } else {
        tcWriteByte(w, cast(ubyte)(typeId & 0x0f));
        tcWriteI16(w, fieldId);
    }
    w.lastFieldStack[w.depth] = fieldId;
}

void tcWriteBoolField(TCompactWriter* w, short fieldId, bool val) {
    tcWriteFieldHeader(w, fieldId, val ? CT_BOOLEAN_TRUE : CT_BOOLEAN_FALSE);
}

void tcWriteI16Field(TCompactWriter* w, short fieldId, short val) {
    tcWriteFieldHeader(w, fieldId, CT_I16);
    tcWriteI16(w, val);
}

void tcWriteI32Field(TCompactWriter* w, short fieldId, int val) {
    tcWriteFieldHeader(w, fieldId, CT_I32);
    tcWriteI32(w, val);
}

void tcWriteI64Field(TCompactWriter* w, short fieldId, long val) {
    tcWriteFieldHeader(w, fieldId, CT_I64);
    tcWriteI64(w, val);
}

void tcWriteBinaryField(TCompactWriter* w, short fieldId, const(ubyte)* data, uint len) {
    tcWriteFieldHeader(w, fieldId, CT_BINARY);
    tcWriteBinary(w, data, len);
}

void tcWriteListBegin(TCompactWriter* w, ubyte elemType, uint size) {
    if (size < 15u) {
        tcWriteByte(w, cast(ubyte)((size << 4) | (elemType & 0x0f)));
    } else {
        tcWriteByte(w, cast(ubyte)(0xf0u | (elemType & 0x0f)));
        tcWriteVarint32(w, size);
    }
}

void tcWriteMapBegin(TCompactWriter* w, ubyte keyType, ubyte valType, uint size) {
    if (size == 0u) {
        tcWriteByte(w, 0);
    } else {
        tcWriteVarint32(w, size);
        tcWriteByte(w, cast(ubyte)(((keyType & 0x0f) << 4) | (valType & 0x0f)));
    }
}

// ---- Thrift Compact Protocol Reader ----

struct TCompactReader {
    const(ubyte)* buf;
    uint len;
    uint pos;
    short[THRIFT_MAX_DEPTH] lastFieldStack;
    int depth;
    bool err;
    bool pendingBoolValid;
    bool pendingBoolVal;
}

void tcReaderInit(TCompactReader* r, const(ubyte)* buf, uint len) {
    r.buf = buf;
    r.len = len;
    r.pos = 0;
    r.depth = 0;
    r.lastFieldStack[0] = 0;
    r.err = false;
    r.pendingBoolValid = false;
    r.pendingBoolVal = false;
}

ubyte tcReadByte(TCompactReader* r) {
    if (r.pos >= r.len) {
        r.err = true;
        return 0;
    }
    return r.buf[r.pos++];
}

uint tcReadVarint32(TCompactReader* r) {
    uint result = 0;
    uint shift = 0;
    while (true) {
        ubyte b = tcReadByte(r);
        if (r.err) return 0;
        result |= (cast(uint)(b & 0x7f)) << shift;
        if ((b & 0x80) == 0) break;
        shift += 7;
        if (shift >= 35) {
            r.err = true;
            return 0;
        }
    }
    return result;
}

ulong tcReadVarint64(TCompactReader* r) {
    ulong result = 0;
    uint shift = 0;
    while (true) {
        ubyte b = tcReadByte(r);
        if (r.err) return 0;
        result |= (cast(ulong)(b & 0x7f)) << shift;
        if ((b & 0x80) == 0) break;
        shift += 7;
        if (shift >= 70) {
            r.err = true;
            return 0;
        }
    }
    return result;
}

short tcReadI16(TCompactReader* r) {
    return cast(short)unzigzag32(tcReadVarint32(r));
}

int tcReadI32(TCompactReader* r) {
    return unzigzag32(tcReadVarint32(r));
}

long tcReadI64(TCompactReader* r) {
    return unzigzag64(tcReadVarint64(r));
}

double tcReadDouble(TCompactReader* r) {
    ulong bits = 0;
    for (int i = 0; i < 8; i++) {
        bits |= (cast(ulong)tcReadByte(r)) << (i * 8);
    }
    return *cast(double*)&bits;
}

bool tcReadBool(TCompactReader* r) {
    if (r.pendingBoolValid) {
        r.pendingBoolValid = false;
        return r.pendingBoolVal;
    }
    return tcReadByte(r) == CT_BOOLEAN_TRUE;
}

uint tcReadBinaryInto(TCompactReader* r, ubyte* dst, uint maxCap) {
    uint n = tcReadVarint32(r);
    if (r.err || r.pos + n > r.len) {
        r.err = true;
        return 0;
    }
    uint copyN = n < maxCap ? n : maxCap;
    for (uint i = 0; i < copyN; i++) {
        dst[i] = r.buf[r.pos + i];
    }
    r.pos += n;
    return copyN;
}

void tcReadStructBegin(TCompactReader* r) {
    if (r.depth + 1 >= THRIFT_MAX_DEPTH) {
        r.err = true;
        return;
    }
    r.depth++;
    r.lastFieldStack[r.depth] = 0;
}

void tcReadStructEnd(TCompactReader* r) {
    if (r.depth > 0) r.depth--;
}

// Reads next field header. Returns false on CT_STOP or error.
bool tcReadFieldBegin(TCompactReader* r, short* outFieldId, ubyte* outTypeId) {
    ubyte hdr = tcReadByte(r);
    if (r.err || hdr == CT_STOP) {
        *outFieldId = 0;
        *outTypeId = CT_STOP;
        return false;
    }
    ubyte typeId = cast(ubyte)(hdr & 0x0f);
    short delta = cast(short)((hdr >> 4) & 0x0f);
    short fid;
    if (delta == 0) {
        fid = tcReadI16(r);
    } else {
        fid = cast(short)(r.lastFieldStack[r.depth] + delta);
    }
    r.lastFieldStack[r.depth] = fid;
    if (typeId == CT_BOOLEAN_TRUE) {
        r.pendingBoolValid = true;
        r.pendingBoolVal = true;
    } else if (typeId == CT_BOOLEAN_FALSE) {
        r.pendingBoolValid = true;
        r.pendingBoolVal = false;
    }
    *outFieldId = fid;
    *outTypeId = typeId;
    return !r.err;
}

void tcReadListBegin(TCompactReader* r, ubyte* outElemType, uint* outSize) {
    ubyte hdr = tcReadByte(r);
    *outElemType = cast(ubyte)(hdr & 0x0f);
    uint sz = cast(uint)((hdr >> 4) & 0x0f);
    if (sz == 15u) {
        sz = tcReadVarint32(r);
    }
    *outSize = sz;
}

// Forward-compatibility recursive skipper for unknown Thrift Compact fields
void tcSkipValue(TCompactReader* r, ubyte typeId, int guardDepth) {
    if (r.err || guardDepth > 16) {
        r.err = true;
        return;
    }
    switch (typeId) {
        case CT_BOOLEAN_TRUE:
        case CT_BOOLEAN_FALSE:
            if (r.pendingBoolValid) {
                r.pendingBoolValid = false;
            } else {
                tcReadByte(r);
            }
            break;
        case CT_BYTE:
            tcReadByte(r);
            break;
        case CT_I16:
            tcReadI16(r);
            break;
        case CT_I32:
            tcReadI32(r);
            break;
        case CT_I64:
            tcReadI64(r);
            break;
        case CT_DOUBLE:
            tcReadDouble(r);
            break;
        case CT_BINARY: {
            uint n = tcReadVarint32(r);
            if (r.pos + n > r.len) { r.err = true; return; }
            r.pos += n;
            break;
        }
        case CT_LIST:
        case CT_SET: {
            ubyte et;
            uint sz;
            tcReadListBegin(r, &et, &sz);
            for (uint i = 0; i < sz && !r.err; i++) {
                tcSkipValue(r, et, guardDepth + 1);
            }
            break;
        }
        case CT_MAP: {
            uint sz = tcReadVarint32(r);
            if (sz > 0 && !r.err) {
                ubyte kv = tcReadByte(r);
                ubyte kt = cast(ubyte)((kv >> 4) & 0x0f);
                ubyte vt = cast(ubyte)(kv & 0x0f);
                for (uint i = 0; i < sz && !r.err; i++) {
                    tcSkipValue(r, kt, guardDepth + 1);
                    tcSkipValue(r, vt, guardDepth + 1);
                }
            }
            break;
        }
        case CT_STRUCT: {
            tcReadStructBegin(r);
            short fid;
            ubyte ft;
            while (tcReadFieldBegin(r, &fid, &ft)) {
                tcSkipValue(r, ft, guardDepth + 1);
            }
            tcReadStructEnd(r);
            break;
        }
        default:
            r.err = true;
            break;
    }
}
