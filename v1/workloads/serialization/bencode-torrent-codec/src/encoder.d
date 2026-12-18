module encoder;
import types;

extern(C) @nogc nothrow:

private struct Writer {
    ubyte* buf;
    uint cap;
    uint pos;
}

private bool putByte(Writer* w, ubyte b) {
    if (w.pos >= w.cap) return false;
    w.buf[w.pos++] = b;
    return true;
}

private bool putBytes(Writer* w, const(ubyte)* p, uint n) {
    if (w.pos + n > w.cap) return false;
    for (uint i = 0; i < n; i++) w.buf[w.pos++] = p[i];
    return true;
}

private bool putU64Dec(Writer* w, ulong v) {
    if (v == 0) return putByte(w, '0');
    ubyte[24] rev;
    uint n = 0;
    while (v > 0) {
        rev[n++] = cast(ubyte)('0' + (v % 10UL));
        v /= 10UL;
    }
    while (n > 0) {
        if (!putByte(w, rev[--n])) return false;
    }
    return true;
}

private bool putI64Dec(Writer* w, long v) {
    if (v < 0) {
        if (!putByte(w, '-')) return false;
        ulong uv = (v == long.min) ? 9223372036854775808UL : cast(ulong)(-v);
        return putU64Dec(w, uv);
    }
    return putU64Dec(w, cast(ulong)v);
}

private bool encodeNode(Writer* w, int id, uint depth) {
    if (id < 0 || depth > MAX_DEPTH) return false;
    BVal* v = &g_vals[id];
    final switch (v.kind) {
        case BKind.Int:
            return putByte(w, 'i') && putI64Dec(w, v.intVal) && putByte(w, 'e');
        case BKind.Bytes:
            return putU64Dec(w, v.len) && putByte(w, ':') && putBytes(w, &g_strPool[v.off], v.len);
        case BKind.List:
            if (!putByte(w, 'l')) return false;
            for (uint i = 0; i < v.len; i++) {
                if (!encodeNode(w, g_listElems[v.off + i], depth + 1)) return false;
            }
            return putByte(w, 'e');
        case BKind.Dict:
            if (!putByte(w, 'd')) return false;
            // Sort dictionary keys in canonical raw-byte lexicographical order
            if (v.len > 64) return false;
            uint[64] order;
            for (uint i = 0; i < v.len; i++) order[i] = i;
            for (uint i = 1; i < v.len; i++) {
                uint curIdx = order[i];
                BDictEntry* curE = &g_dictEntries[v.off + curIdx];
                uint j = i;
                while (j > 0) {
                    BDictEntry* prevE = &g_dictEntries[v.off + order[j - 1]];
                    if (cmpBytes(&g_strPool[prevE.keyOff], prevE.keyLen, &g_strPool[curE.keyOff], curE.keyLen) <= 0) {
                        break;
                    }
                    order[j] = order[j - 1];
                    j--;
                }
                order[j] = curIdx;
            }
            for (uint i = 0; i < v.len; i++) {
                BDictEntry* e = &g_dictEntries[v.off + order[i]];
                if (i > 0) {
                    BDictEntry* prev = &g_dictEntries[v.off + order[i - 1]];
                    if (cmpBytes(&g_strPool[prev.keyOff], prev.keyLen, &g_strPool[e.keyOff], e.keyLen) == 0) {
                        return false; // duplicate key
                    }
                }
                if (!putU64Dec(w, e.keyLen) || !putByte(w, ':') || !putBytes(w, &g_strPool[e.keyOff], e.keyLen)) {
                    return false;
                }
                if (!encodeNode(w, e.valId, depth + 1)) return false;
            }
            return putByte(w, 'e');
    }
}

bool encodeBencode(int rootId, ubyte* outBuf, uint outCap, uint* outLen) {
    Writer w;
    w.buf = outBuf;
    w.cap = outCap;
    w.pos = 0;
    if (!encodeNode(&w, rootId, 0)) return false;
    *outLen = w.pos;
    return true;
}
