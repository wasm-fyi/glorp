module toml_types;

@nogc nothrow:

enum TomlKind : ubyte {
    Table = 0,
    ArrayOfTables = 1,
    InlineTable = 2,
    Array = 3,
    Str = 4,
    Int = 5,
    Float = 6,
    Bool = 7,
    DateTime = 8,
}

enum MAX_NODES = 512;
enum MAX_ENTRIES = 1024;
enum MAX_STR_BYTES = 16384;
enum MAX_PATH_DEPTH = 16;

struct TomlNode {
    TomlKind kind;
    int firstChild; // index into entries (for Table/InlineTable) or items (for Array/ArrayOfTables)
    int childCount;
    int strOff;
    int strLen;
    long intVal;
    double floatVal = 0.0;
    bool boolVal;
    bool preferLiteral;
}

struct TomlEntry {
    int keyOff;
    int keyLen;
    int nodeIdx;
    int nextIdx; // linked list per table/array (-1 terminated)
}

struct DottedPath {
    @nogc nothrow:
    int[MAX_PATH_DEPTH] segOff;
    int[MAX_PATH_DEPTH] segLen;
    int depth;

    void clear() {
        depth = 0;
    }

    bool push(int off, int len) {
        if (depth >= MAX_PATH_DEPTH) return false;
        segOff[depth] = off;
        segLen[depth] = len;
        depth++;
        return true;
    }

    void pop() {
        if (depth > 0) depth--;
    }
}

struct TomlArena {
    @nogc nothrow:
    TomlNode[MAX_NODES] nodes;
    int nodeCount;
    TomlEntry[MAX_ENTRIES] entries;
    int entryCount;
    char[MAX_STR_BYTES] strPool = 0;
    int strUsed;

    void reset() {
        nodeCount = 0;
        entryCount = 0;
        strUsed = 0;
    }

    int internStr(const(char)* s, int len, out int outLen) {
        if (len < 0) len = 0;
        if (strUsed + len > MAX_STR_BYTES) {
            len = MAX_STR_BYTES - strUsed;
        }
        int off = strUsed;
        for (int i = 0; i < len; i++) {
            strPool[off + i] = s[i];
        }
        strUsed += len;
        outLen = len;
        return off;
    }

    int internCStr(const(char)* s, out int outLen) {
        int len = 0;
        while (s[len] != '\0') len++;
        return internStr(s, len, outLen);
    }

    int newNode(TomlKind kind) {
        if (nodeCount >= MAX_NODES) return -1;
        int idx = nodeCount++;
        nodes[idx].kind = kind;
        nodes[idx].firstChild = -1;
        nodes[idx].childCount = 0;
        nodes[idx].strOff = 0;
        nodes[idx].strLen = 0;
        nodes[idx].intVal = 0;
        nodes[idx].floatVal = 0.0;
        nodes[idx].boolVal = false;
        nodes[idx].preferLiteral = false;
        return idx;
    }

    int makeTable() { return newNode(TomlKind.Table); }
    int makeArrayOfTables() { return newNode(TomlKind.ArrayOfTables); }
    int makeInlineTable() { return newNode(TomlKind.InlineTable); }
    int makeArray() { return newNode(TomlKind.Array); }

    int makeStr(const(char)* s, int len, bool preferLiteral = false) {
        int idx = newNode(TomlKind.Str);
        if (idx < 0) return -1;
        int actualLen = 0;
        nodes[idx].strOff = internStr(s, len, actualLen);
        nodes[idx].strLen = actualLen;
        nodes[idx].preferLiteral = preferLiteral;
        return idx;
    }

    int makeCStr(const(char)* s, bool preferLiteral = false) {
        int len = 0;
        while (s[len] != '\0') len++;
        return makeStr(s, len, preferLiteral);
    }

    int makeDateTime(const(char)* s) {
        int idx = newNode(TomlKind.DateTime);
        if (idx < 0) return -1;
        int actualLen = 0;
        nodes[idx].strOff = internCStr(s, actualLen);
        nodes[idx].strLen = actualLen;
        return idx;
    }

    int makeInt(long v) {
        int idx = newNode(TomlKind.Int);
        if (idx < 0) return -1;
        nodes[idx].intVal = v;
        return idx;
    }

    int makeFloat(double v) {
        int idx = newNode(TomlKind.Float);
        if (idx < 0) return -1;
        nodes[idx].floatVal = v;
        return idx;
    }

    int makeBool(bool v) {
        int idx = newNode(TomlKind.Bool);
        if (idx < 0) return -1;
        nodes[idx].boolVal = v;
        return idx;
    }

    void addField(int parentIdx, const(char)* key, int valIdx) {
        if (parentIdx < 0 || valIdx < 0 || entryCount >= MAX_ENTRIES) return;
        int kLen = 0;
        int kOff = internCStr(key, kLen);
        int eIdx = entryCount++;
        entries[eIdx].keyOff = kOff;
        entries[eIdx].keyLen = kLen;
        entries[eIdx].nodeIdx = valIdx;
        entries[eIdx].nextIdx = -1;

        if (nodes[parentIdx].firstChild < 0) {
            nodes[parentIdx].firstChild = eIdx;
        } else {
            int cur = nodes[parentIdx].firstChild;
            while (entries[cur].nextIdx >= 0) {
                cur = entries[cur].nextIdx;
            }
            entries[cur].nextIdx = eIdx;
        }
        nodes[parentIdx].childCount++;
    }

    void addItem(int arrIdx, int itemIdx) {
        if (arrIdx < 0 || itemIdx < 0 || entryCount >= MAX_ENTRIES) return;
        int eIdx = entryCount++;
        entries[eIdx].keyOff = 0;
        entries[eIdx].keyLen = 0;
        entries[eIdx].nodeIdx = itemIdx;
        entries[eIdx].nextIdx = -1;

        if (nodes[arrIdx].firstChild < 0) {
            nodes[arrIdx].firstChild = eIdx;
        } else {
            int cur = nodes[arrIdx].firstChild;
            while (entries[cur].nextIdx >= 0) {
                cur = entries[cur].nextIdx;
            }
            entries[cur].nextIdx = eIdx;
        }
        nodes[arrIdx].childCount++;
    }
}

bool isBareKeyChar(ubyte c) {
    if (c >= 'A' && c <= 'Z') return true;
    if (c >= 'a' && c <= 'z') return true;
    if (c >= '0' && c <= '9') return true;
    return c == '_' || c == '-';
}

bool isValidBareKey(const(char)* s, int len) {
    if (len <= 0) return false;
    for (int i = 0; i < len; i++) {
        if (!isBareKeyChar(cast(ubyte)s[i])) return false;
    }
    return true;
}

bool isLiteralSafe(const(char)* s, int len) {
    for (int i = 0; i < len; i++) {
        ubyte c = cast(ubyte)s[i];
        if (c == '\'' || c < 0x20 || c == 0x7f) return false;
    }
    return true;
}

bool hasNewline(const(char)* s, int len) {
    for (int i = 0; i < len; i++) {
        if (s[i] == '\n') return true;
    }
    return false;
}

int compareKeys(const(TomlArena)* arena, int offA, int lenA, int offB, int lenB) {
    int n = lenA < lenB ? lenA : lenB;
    for (int i = 0; i < n; i++) {
        ubyte ca = cast(ubyte)arena.strPool[offA + i];
        ubyte cb = cast(ubyte)arena.strPool[offB + i];
        if (ca < cb) return -1;
        if (ca > cb) return 1;
    }
    if (lenA < lenB) return -1;
    if (lenA > lenB) return 1;
    return 0;
}
