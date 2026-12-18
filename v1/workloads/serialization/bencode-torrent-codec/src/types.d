module types;

extern(C) @nogc nothrow:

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

size_t strlen(const(char)* s) {
    size_t n = 0;
    while (s[n] != '\0') n++;
    return n;
}

enum uint MAX_VALS = 8192;
enum uint MAX_ELEMS = 8192;
enum uint MAX_DICT_ENTRIES = 8192;
enum uint STR_POOL_CAP = 262144;
enum uint MAX_DEPTH = 64;

enum BKind : ubyte {
    Int = 0,
    Bytes = 1,
    List = 2,
    Dict = 3,
}

struct BDictEntry {
    uint keyOff;
    uint keyLen;
    int valId;
}

struct BVal {
    BKind kind;
    long intVal;
    uint off;
    uint len;
    uint rawStart;
    uint rawEnd;
}

__gshared BVal[MAX_VALS] g_vals;
__gshared uint g_valCount = 0;

__gshared int[MAX_ELEMS] g_listElems;
__gshared uint g_listCount = 0;

__gshared BDictEntry[MAX_DICT_ENTRIES] g_dictEntries;
__gshared uint g_dictCount = 0;

__gshared ubyte[STR_POOL_CAP] g_strPool;
__gshared uint g_strLen = 0;

void arenaReset() {
    g_valCount = 0;
    g_listCount = 0;
    g_dictCount = 0;
    g_strLen = 0;
}

int cmpBytes(const(ubyte)* a, uint alen, const(ubyte)* b, uint blen) {
    uint n = alen < blen ? alen : blen;
    for (uint i = 0; i < n; i++) {
        if (a[i] < b[i]) return -1;
        if (a[i] > b[i]) return 1;
    }
    if (alen < blen) return -1;
    if (alen > blen) return 1;
    return 0;
}

bool bytesEq(const(ubyte)* a, const(ubyte)* b, uint n) {
    for (uint i = 0; i < n; i++) {
        if (a[i] != b[i]) return false;
    }
    return true;
}

int allocPoolBytes(const(ubyte)* src, uint n, uint* outOff) {
    if (g_strLen + n > STR_POOL_CAP) return -1;
    uint off = g_strLen;
    for (uint i = 0; i < n; i++) {
        g_strPool[off + i] = src[i];
    }
    g_strLen += n;
    *outOff = off;
    return 0;
}

int mkInt(long v) {
    if (g_valCount >= MAX_VALS) return -1;
    int id = cast(int)g_valCount++;
    g_vals[id].kind = BKind.Int;
    g_vals[id].intVal = v;
    g_vals[id].off = 0;
    g_vals[id].len = 0;
    g_vals[id].rawStart = 0;
    g_vals[id].rawEnd = 0;
    return id;
}

int mkBytes(const(ubyte)* src, uint len) {
    if (g_valCount >= MAX_VALS) return -1;
    uint off = 0;
    if (allocPoolBytes(src, len, &off) != 0) return -1;
    int id = cast(int)g_valCount++;
    g_vals[id].kind = BKind.Bytes;
    g_vals[id].intVal = 0;
    g_vals[id].off = off;
    g_vals[id].len = len;
    g_vals[id].rawStart = 0;
    g_vals[id].rawEnd = 0;
    return id;
}

int mkBytesCStr(const(char)* s) {
    uint len = 0;
    while (s[len] != '\0') len++;
    return mkBytes(cast(const(ubyte)*)s, len);
}

int mkList(const(int)* elems, uint count) {
    if (g_valCount >= MAX_VALS || g_listCount + count > MAX_ELEMS) return -1;
    uint off = g_listCount;
    for (uint i = 0; i < count; i++) {
        g_listElems[off + i] = elems[i];
    }
    g_listCount += count;
    int id = cast(int)g_valCount++;
    g_vals[id].kind = BKind.List;
    g_vals[id].intVal = 0;
    g_vals[id].off = off;
    g_vals[id].len = count;
    g_vals[id].rawStart = 0;
    g_vals[id].rawEnd = 0;
    return id;
}

int mkDict(const(BDictEntry)* entries, uint count) {
    if (g_valCount >= MAX_VALS || g_dictCount + count > MAX_DICT_ENTRIES) return -1;
    uint off = g_dictCount;
    for (uint i = 0; i < count; i++) {
        g_dictEntries[off + i] = entries[i];
    }
    g_dictCount += count;
    int id = cast(int)g_valCount++;
    g_vals[id].kind = BKind.Dict;
    g_vals[id].intVal = 0;
    g_vals[id].off = off;
    g_vals[id].len = count;
    g_vals[id].rawStart = 0;
    g_vals[id].rawEnd = 0;
    return id;
}

BDictEntry makeEntry(const(char)* key, int valId) {
    BDictEntry e;
    uint klen = 0;
    while (key[klen] != '\0') klen++;
    uint off = 0;
    if (allocPoolBytes(cast(const(ubyte)*)key, klen, &off) != 0) {
        e.keyOff = 0;
        e.keyLen = 0;
        e.valId = -1;
        return e;
    }
    e.keyOff = off;
    e.keyLen = klen;
    e.valId = valId;
    return e;
}

int dictLookup(int dictId, const(char)* key) {
    if (dictId < 0 || g_vals[dictId].kind != BKind.Dict) return -1;
    uint klen = 0;
    while (key[klen] != '\0') klen++;
    uint off = g_vals[dictId].off;
    uint len = g_vals[dictId].len;
    for (uint i = 0; i < len; i++) {
        BDictEntry* e = &g_dictEntries[off + i];
        if (e.keyLen == klen && bytesEq(&g_strPool[e.keyOff], cast(const(ubyte)*)key, klen)) {
            return e.valId;
        }
    }
    return -1;
}

bool bvalEqual(int a, int b) {
    if (a < 0 || b < 0) return false;
    BVal* va = &g_vals[a];
    BVal* vb = &g_vals[b];
    if (va.kind != vb.kind) return false;
    final switch (va.kind) {
        case BKind.Int:
            return va.intVal == vb.intVal;
        case BKind.Bytes:
            return va.len == vb.len && bytesEq(&g_strPool[va.off], &g_strPool[vb.off], va.len);
        case BKind.List:
            if (va.len != vb.len) return false;
            for (uint i = 0; i < va.len; i++) {
                if (!bvalEqual(g_listElems[va.off + i], g_listElems[vb.off + i])) return false;
            }
            return true;
        case BKind.Dict:
            if (va.len != vb.len) return false;
            for (uint i = 0; i < va.len; i++) {
                BDictEntry* ea = &g_dictEntries[va.off + i];
                BDictEntry* eb = &g_dictEntries[vb.off + i];
                if (ea.keyLen != eb.keyLen) return false;
                if (!bytesEq(&g_strPool[ea.keyOff], &g_strPool[eb.keyOff], ea.keyLen)) return false;
                if (!bvalEqual(ea.valId, eb.valId)) return false;
            }
            return true;
    }
}

ulong fnv1aU64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

ulong fnv1aBytes(ulong h, const(ubyte)* p, uint n) {
    for (uint i = 0; i < n; i++) {
        h ^= cast(ulong)p[i];
        h *= 1099511628211UL;
    }
    return h;
}

ulong bvalHash(int id, uint depth) {
    if (id < 0 || depth > MAX_DEPTH) return 0xDEADBEEFUL;
    BVal* v = &g_vals[id];
    ulong h = fnv1aU64(14695981039346656037UL, cast(ulong)v.kind);
    final switch (v.kind) {
        case BKind.Int:
            return fnv1aU64(h, cast(ulong)v.intVal);
        case BKind.Bytes:
            h = fnv1aU64(h, v.len);
            return fnv1aBytes(h, &g_strPool[v.off], v.len);
        case BKind.List:
            h = fnv1aU64(h, v.len);
            for (uint i = 0; i < v.len; i++) {
                h = fnv1aU64(h, bvalHash(g_listElems[v.off + i], depth + 1));
            }
            return h;
        case BKind.Dict:
            h = fnv1aU64(h, v.len);
            for (uint i = 0; i < v.len; i++) {
                BDictEntry* e = &g_dictEntries[v.off + i];
                h = fnv1aBytes(h, &g_strPool[e.keyOff], e.keyLen);
                h = fnv1aU64(h, bvalHash(e.valId, depth + 1));
            }
            return h;
    }
}
