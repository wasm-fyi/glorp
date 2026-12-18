module parser;
import types;

extern(C) @nogc nothrow:

private struct Cursor {
    const(ubyte)* buf;
    uint len;
    uint pos;
    bool strictOrder;
}

private bool parseIntVal(Cursor* c, int* outId) {
    if (c.pos >= c.len || c.buf[c.pos] != 'i') return false;
    uint start = c.pos;
    c.pos++;
    if (c.pos >= c.len) return false;

    bool neg = false;
    if (c.buf[c.pos] == '-') {
        neg = true;
        c.pos++;
        if (c.pos >= c.len) return false;
        // BEP 3: "-0" is invalid, and "-0..." is invalid
        if (c.buf[c.pos] == '0') return false;
    }

    uint digitStart = c.pos;
    if (c.buf[c.pos] < '0' || c.buf[c.pos] > '9') return false;
    if (c.buf[c.pos] == '0') {
        c.pos++;
        if (c.pos >= c.len || c.buf[c.pos] != 'e') return false; // reject leading zeros like i03e or i00e
        c.pos++;
        int id = mkInt(0);
        if (id < 0) return false;
        g_vals[id].rawStart = start;
        g_vals[id].rawEnd = c.pos;
        *outId = id;
        return true;
    }

    ulong acc = 0;
    while (c.pos < c.len && c.buf[c.pos] >= '0' && c.buf[c.pos] <= '9') {
        ulong d = cast(ulong)(c.buf[c.pos] - '0');
        // Check overflow against i64 limits
        ulong limit = neg ? 9223372036854775808UL : 9223372036854775807UL;
        if (acc > (limit - d) / 10UL) return false;
        acc = acc * 10UL + d;
        c.pos++;
    }
    if (c.pos == digitStart || c.pos >= c.len || c.buf[c.pos] != 'e') return false;
    c.pos++;

    long signedVal = neg ? (acc == 9223372036854775808UL ? long.min : -cast(long)acc) : cast(long)acc;
    int id = mkInt(signedVal);
    if (id < 0) return false;
    g_vals[id].rawStart = start;
    g_vals[id].rawEnd = c.pos;
    *outId = id;
    return true;
}

private bool parseByteStrRaw(Cursor* c, const(ubyte)** outPtr, uint* outLen) {
    if (c.pos >= c.len) return false;
    ubyte first = c.buf[c.pos];
    if (first < '0' || first > '9') return false;

    ulong slen = 0;
    if (first == '0') {
        c.pos++;
        if (c.pos >= c.len || c.buf[c.pos] != ':') return false; // reject leading zeros like 03:abc
        c.pos++;
    } else {
        while (c.pos < c.len && c.buf[c.pos] >= '0' && c.buf[c.pos] <= '9') {
            slen = slen * 10UL + cast(ulong)(c.buf[c.pos] - '0');
            if (slen > 16 * 1024 * 1024) return false;
            c.pos++;
        }
        if (c.pos >= c.len || c.buf[c.pos] != ':') return false;
        c.pos++;
    }

    if (slen > cast(ulong)(c.len - c.pos)) return false;
    *outPtr = &c.buf[c.pos];
    *outLen = cast(uint)slen;
    c.pos += cast(uint)slen;
    return true;
}

private bool parseValue(Cursor* c, uint depth, int* outId) {
    if (depth > MAX_DEPTH || c.pos >= c.len) return false;
    ubyte ch = c.buf[c.pos];

    if (ch == 'i') {
        return parseIntVal(c, outId);
    }

    if (ch >= '0' && ch <= '9') {
        uint start = c.pos;
        const(ubyte)* p = null;
        uint n = 0;
        if (!parseByteStrRaw(c, &p, &n)) return false;
        int id = mkBytes(p, n);
        if (id < 0) return false;
        g_vals[id].rawStart = start;
        g_vals[id].rawEnd = c.pos;
        *outId = id;
        return true;
    }

    if (ch == 'l') {
        uint start = c.pos;
        c.pos++;
        int[128] localElems;
        uint cnt = 0;
        while (true) {
            if (c.pos >= c.len) return false;
            if (c.buf[c.pos] == 'e') {
                c.pos++;
                break;
            }
            if (cnt >= 128) return false;
            int elId = -1;
            if (!parseValue(c, depth + 1, &elId)) return false;
            localElems[cnt++] = elId;
        }
        int id = mkList(&localElems[0], cnt);
        if (id < 0) return false;
        g_vals[id].rawStart = start;
        g_vals[id].rawEnd = c.pos;
        *outId = id;
        return true;
    }

    if (ch == 'd') {
        uint start = c.pos;
        c.pos++;
        BDictEntry[64] localEntries;
        uint cnt = 0;
        const(ubyte)* prevPtr = null;
        uint prevLen = 0;
        bool hasPrev = false;

        while (true) {
            if (c.pos >= c.len) return false;
            if (c.buf[c.pos] == 'e') {
                c.pos++;
                break;
            }
            if (cnt >= 64) return false;
            const(ubyte)* kptr = null;
            uint klen = 0;
            if (!parseByteStrRaw(c, &kptr, &klen)) return false;

            if (c.strictOrder && hasPrev) {
                // Canonical Bencode requires strictly ascending raw-byte lexicographical key order
                if (cmpBytes(prevPtr, prevLen, kptr, klen) >= 0) return false;
            }
            prevPtr = kptr;
            prevLen = klen;
            hasPrev = true;

            uint kOff = 0;
            if (allocPoolBytes(kptr, klen, &kOff) != 0) return false;

            int valId = -1;
            if (!parseValue(c, depth + 1, &valId)) return false;

            BDictEntry ent;
            ent.keyOff = kOff;
            ent.keyLen = klen;
            ent.valId = valId;
            localEntries[cnt++] = ent;
        }
        int id = mkDict(&localEntries[0], cnt);
        if (id < 0) return false;
        g_vals[id].rawStart = start;
        g_vals[id].rawEnd = c.pos;
        *outId = id;
        return true;
    }

    return false;
}

bool parseBencode(const(ubyte)* buf, uint len, bool strictOrder, int* outRoot) {
    Cursor c;
    c.buf = buf;
    c.len = len;
    c.pos = 0;
    c.strictOrder = strictOrder;
    int root = -1;
    if (!parseValue(&c, 0, &root)) return false;
    if (c.pos != c.len) return false;
    *outRoot = root;
    return true;
}
