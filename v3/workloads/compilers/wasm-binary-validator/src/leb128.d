module leb128;

nothrow @nogc:

struct Reader {
    const(ubyte)* buf;
    uint pos;
    uint end;
    bool err;
}

Reader makeReader(const(ubyte)* buf, uint len) {
    return Reader(buf, 0, len, false);
}

bool atEnd(ref Reader r) {
    return r.pos >= r.end;
}

ubyte readU8(ref Reader r) {
    if (r.pos >= r.end) {
        r.err = true;
        return 0;
    }
    return r.buf[r.pos++];
}

uint readULEB32(ref Reader r) {
    uint res = 0;
    uint shift = 0;
    for (uint i = 0; i < 5; i++) {
        ubyte b = readU8(r);
        if (r.err) return 0;
        res |= cast(uint)(b & 0x7f) << shift;
        if ((b & 0x80) == 0) {
            return res;
        }
        shift += 7;
    }
    r.err = true;
    return 0;
}

long readSLEB64(ref Reader r) {
    long res = 0;
    uint shift = 0;
    ubyte b = 0;
    for (uint i = 0; i < 10; i++) {
        b = readU8(r);
        if (r.err) return 0;
        res |= cast(long)(b & 0x7f) << shift;
        shift += 7;
        if ((b & 0x80) == 0) {
            if (shift < 64 && (b & 0x40) != 0) {
                res |= (~0L) << shift;
            }
            return res;
        }
    }
    r.err = true;
    return 0;
}

int readSLEB33(ref Reader r) {
    long v = readSLEB64(r);
    return cast(int)v;
}

// Decode a Wasm 3.0 valtype byte stream into internal ValType code
int decodeValType(ref Reader r) {
    ubyte b = readU8(r);
    if (r.err) return 0;
    switch (b) {
        case 0x7f: return 1; // i32
        case 0x7e: return 2; // i64
        case 0x7d: return 3; // f32
        case 0x7c: return 4; // f64
        case 0x7b: return 5; // v128
        case 0x70: return 6; // funcref
        case 0x6f: return 7; // externref
        case 0x69: return 8; // exnref
        case 0x64: { // (ref $t)
            int idx = readSLEB33(r);
            return 100 + idx;
        }
        case 0x63: { // (ref null $t)
            int idx = readSLEB33(r);
            return 10000 + idx;
        }
        default:
            r.err = true;
            return 0;
    }
}
