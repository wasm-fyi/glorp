module toml_emitter;

import toml_types;

@nogc nothrow:

enum MAX_OUT_BYTES = 32768;
enum MAX_SORT_SLOTS = 128;

struct EmitStats {
    int bytesWritten;
    int tableHeaders;
    int arrayTableHeaders;
    int scalarEntries;
    int inlineTables;
    int arrays;
    int quotedKeys;
    int bareKeys;
    bool validStructure;
}

struct TomlEmitter {
    @nogc nothrow:
    char[MAX_OUT_BYTES] outBuf = 0;
    int outLen;
    DottedPath path;
    EmitStats stats;

    void reset() {
        outLen = 0;
        path.clear();
        stats.bytesWritten = 0;
        stats.tableHeaders = 0;
        stats.arrayTableHeaders = 0;
        stats.scalarEntries = 0;
        stats.inlineTables = 0;
        stats.arrays = 0;
        stats.quotedKeys = 0;
        stats.bareKeys = 0;
        stats.validStructure = true;
    }

    void putChar(char c) {
        if (outLen < MAX_OUT_BYTES) {
            outBuf[outLen++] = c;
        }
    }

    void putCStr(const(char)* s) {
        int i = 0;
        while (s[i] != '\0') {
            putChar(s[i]);
            i++;
        }
    }

    void putSlice(const(char)* s, int len) {
        for (int i = 0; i < len; i++) {
            putChar(s[i]);
        }
    }

    void putHex2(ubyte v) {
        immutable char* hex = "0123456789ABCDEF";
        putChar(hex[(v >> 4) & 0xF]);
        putChar(hex[v & 0xF]);
    }

    void putKey(const(TomlArena)* arena, int off, int len) {
        const(char)* s = &arena.strPool[off];
        if (isValidBareKey(s, len)) {
            putSlice(s, len);
            stats.bareKeys++;
        } else {
            putBasicStr(s, len);
            stats.quotedKeys++;
        }
    }

    void putBasicStr(const(char)* s, int len) {
        putChar('"');
        for (int i = 0; i < len; i++) {
            ubyte c = cast(ubyte)s[i];
            if (c == '"') {
                putCStr("\\\"");
            } else if (c == '\\') {
                putCStr("\\\\");
            } else if (c == '\b') {
                putCStr("\\b");
            } else if (c == '\f') {
                putCStr("\\f");
            } else if (c == '\n') {
                putCStr("\\n");
            } else if (c == '\r') {
                putCStr("\\r");
            } else if (c == '\t') {
                putCStr("\\t");
            } else if (c < 0x20 || c == 0x7f) {
                putCStr("\\u00");
                putHex2(c);
            } else {
                putChar(cast(char)c);
            }
        }
        putChar('"');
    }

    void putTomlStr(const(char)* s, int len, bool preferLiteral) {
        if (hasNewline(s, len)) {
            putCStr("\"\"\"\n");
            for (int i = 0; i < len; i++) {
                ubyte c = cast(ubyte)s[i];
                if (c == '\\') {
                    putCStr("\\\\");
                } else if (c == '"' && i + 2 < len && s[i + 1] == '"' && s[i + 2] == '"') {
                    putCStr("\\\"");
                } else if (c < 0x20 && c != '\n' && c != '\t') {
                    putCStr("\\u00");
                    putHex2(c);
                } else {
                    putChar(cast(char)c);
                }
            }
            putCStr("\"\"\"");
            return;
        }
        if (preferLiteral && isLiteralSafe(s, len)) {
            putChar('\'');
            putSlice(s, len);
            putChar('\'');
            return;
        }
        putBasicStr(s, len);
    }

    void putInt(long v) {
        char[24] tmp;
        int pos = 0;
        ulong mag;
        if (v < 0) {
            putChar('-');
            mag = cast(ulong)(-(v + 1)) + 1UL;
        } else {
            mag = cast(ulong)v;
        }
        if (mag == 0) {
            putChar('0');
            return;
        }
        while (mag > 0) {
            tmp[pos++] = cast(char)('0' + (mag % 10));
            mag /= 10;
        }
        while (pos > 0) {
            putChar(tmp[--pos]);
        }
    }

    void putFloat(double v) {
        if (v != v) {
            putCStr("nan");
            return;
        }
        if (v > 1e308) {
            putCStr("inf");
            return;
        }
        if (v < -1e308) {
            putCStr("-inf");
            return;
        }
        if (v < 0.0) {
            putChar('-');
            v = -v;
        }
        long whole = cast(long)v;
        double frac = v - cast(double)whole;
        putInt(whole);
        putChar('.');
        long scaled = cast(long)(frac * 1000000.0 + 0.5);
        if (scaled >= 1000000) scaled = 999999;
        // Trim trailing zeros, keep at least 1 fractional digit
        int[6] digits;
        long t = scaled;
        for (int i = 5; i >= 0; i--) {
            digits[i] = cast(int)(t % 10);
            t /= 10;
        }
        int last = 5;
        while (last > 0 && digits[last] == 0) {
            last--;
        }
        for (int i = 0; i <= last; i++) {
            putChar(cast(char)('0' + digits[i]));
        }
    }

    void putPathHeader(const(TomlArena)* arena, bool isArrayOfTables) {
        if (outLen > 0 && outBuf[outLen - 1] != '\n') putChar('\n');
        if (outLen > 0) putChar('\n');
        putCStr(isArrayOfTables ? "[[" : "[");
        for (int i = 0; i < path.depth; i++) {
            if (i > 0) putChar('.');
            putKey(arena, path.segOff[i], path.segLen[i]);
        }
        putCStr(isArrayOfTables ? "]]\n" : "]\n");
        if (isArrayOfTables) {
            stats.arrayTableHeaders++;
        } else {
            stats.tableHeaders++;
        }
    }

    void emitValue(const(TomlArena)* arena, int nodeIdx) {
        const(TomlNode)* n = &arena.nodes[nodeIdx];
        final switch (n.kind) {
            case TomlKind.Str:
                putTomlStr(&arena.strPool[n.strOff], n.strLen, n.preferLiteral);
                break;
            case TomlKind.DateTime:
                putSlice(&arena.strPool[n.strOff], n.strLen);
                break;
            case TomlKind.Int:
                putInt(n.intVal);
                break;
            case TomlKind.Float:
                putFloat(n.floatVal);
                break;
            case TomlKind.Bool:
                putCStr(n.boolVal ? "true" : "false");
                break;
            case TomlKind.Array:
                stats.arrays++;
                putChar('[');
                int cur = n.firstChild;
                int idx = 0;
                while (cur >= 0) {
                    if (idx > 0) putCStr(", ");
                    emitValue(arena, arena.entries[cur].nodeIdx);
                    cur = arena.entries[cur].nextIdx;
                    idx++;
                }
                putChar(']');
                break;
            case TomlKind.InlineTable:
            case TomlKind.Table:
                stats.inlineTables++;
                putCStr("{ ");
                int cur = n.firstChild;
                int idx = 0;
                while (cur >= 0) {
                    if (idx > 0) putCStr(", ");
                    putKey(arena, arena.entries[cur].keyOff, arena.entries[cur].keyLen);
                    putCStr(" = ");
                    emitValue(arena, arena.entries[cur].nodeIdx);
                    cur = arena.entries[cur].nextIdx;
                    idx++;
                }
                putCStr(" }");
                break;
            case TomlKind.ArrayOfTables:
                putCStr("[]");
                break;
        }
    }

    private void sortEntries(const(TomlArena)* arena, int* arr, int count) {
        // Insertion sort for deterministic canonical key order
        for (int i = 1; i < count; i++) {
            int keyIdx = arr[i];
            int j = i - 1;
            while (j >= 0 && compareKeys(
                arena,
                arena.entries[arr[j]].keyOff, arena.entries[arr[j]].keyLen,
                arena.entries[keyIdx].keyOff, arena.entries[keyIdx].keyLen
            ) > 0) {
                arr[j + 1] = arr[j];
                j--;
            }
            arr[j + 1] = keyIdx;
        }
    }

    private bool hasOwnScalars(const(TomlArena)* arena, int tableIdx) {
        int cur = arena.nodes[tableIdx].firstChild;
        while (cur >= 0) {
            TomlKind k = arena.nodes[arena.entries[cur].nodeIdx].kind;
            if (k != TomlKind.Table && k != TomlKind.ArrayOfTables) return true;
            cur = arena.entries[cur].nextIdx;
        }
        return false;
    }

    void emitTableContents(const(TomlArena)* arena, int tableIdx, bool isRoot) {
        int[MAX_SORT_SLOTS] sorted;
        int count = 0;
        int cur = arena.nodes[tableIdx].firstChild;
        while (cur >= 0 && count < MAX_SORT_SLOTS) {
            sorted[count++] = cur;
            cur = arena.entries[cur].nextIdx;
        }
        sortEntries(arena, &sorted[0], count);

        // Pass 1: Emit scalar/array/inline-table keys before subtables
        for (int i = 0; i < count; i++) {
            int eIdx = sorted[i];
            int childIdx = arena.entries[eIdx].nodeIdx;
            TomlKind k = arena.nodes[childIdx].kind;
            if (k != TomlKind.Table && k != TomlKind.ArrayOfTables) {
                putKey(arena, arena.entries[eIdx].keyOff, arena.entries[eIdx].keyLen);
                putCStr(" = ");
                emitValue(arena, childIdx);
                putChar('\n');
                stats.scalarEntries++;
            }
        }

        // Pass 2: Emit child [table] and [[array_of_tables]] sections
        for (int i = 0; i < count; i++) {
            int eIdx = sorted[i];
            int childIdx = arena.entries[eIdx].nodeIdx;
            TomlKind k = arena.nodes[childIdx].kind;
            if (k == TomlKind.Table) {
                path.push(arena.entries[eIdx].keyOff, arena.entries[eIdx].keyLen);
                if (hasOwnScalars(arena, childIdx) || arena.nodes[childIdx].childCount == 0) {
                    putPathHeader(arena, false);
                }
                emitTableContents(arena, childIdx, false);
                path.pop();
            } else if (k == TomlKind.ArrayOfTables) {
                path.push(arena.entries[eIdx].keyOff, arena.entries[eIdx].keyLen);
                int itemEntry = arena.nodes[childIdx].firstChild;
                while (itemEntry >= 0) {
                    int elemTable = arena.entries[itemEntry].nodeIdx;
                    putPathHeader(arena, true);
                    emitTableContents(arena, elemTable, false);
                    itemEntry = arena.entries[itemEntry].nextIdx;
                }
                path.pop();
            }
        }
    }

    bool verifyTomlOutput() {
        // Structural check: every line starting with '[' must have balanced brackets and valid header syntax,
        // and every non-empty non-header line outside multiline strings must contain '=' or belong to multiline literal.
        bool inMultiline = false;
        int i = 0;
        while (i < outLen) {
            int lineStart = i;
            while (i < outLen && outBuf[i] != '\n') i++;
            int lineEnd = i;
            if (i < outLen && outBuf[i] == '\n') i++;

            // Trim leading spaces
            int s = lineStart;
            while (s < lineEnd && (outBuf[s] == ' ' || outBuf[s] == '\t')) s++;
            if (s >= lineEnd) continue;

            if (inMultiline) {
                for (int j = s; j + 2 < lineEnd; j++) {
                    if (outBuf[j] == '"' && outBuf[j + 1] == '"' && outBuf[j + 2] == '"') {
                        inMultiline = false;
                        break;
                    }
                }
                continue;
            }

            if (outBuf[s] == '#') continue;

            if (outBuf[s] == '[') {
                bool isArr = (s + 1 < lineEnd && outBuf[s + 1] == '[');
                if (isArr) {
                    if (lineEnd - s < 5 || outBuf[lineEnd - 1] != ']' || outBuf[lineEnd - 2] != ']') {
                        return false;
                    }
                } else {
                    if (lineEnd - s < 3 || outBuf[lineEnd - 1] != ']') {
                        return false;
                    }
                }
            } else {
                bool hasEq = false;
                for (int j = s; j < lineEnd; j++) {
                    if (outBuf[j] == '=') {
                        hasEq = true;
                        break;
                    }
                }
                if (!hasEq) return false;
                for (int j = s; j + 2 < lineEnd; j++) {
                    if (outBuf[j] == '"' && outBuf[j + 1] == '"' && outBuf[j + 2] == '"') {
                        inMultiline = !inMultiline;
                    }
                }
            }
        }
        return !inMultiline;
    }

    void emitDocument(const(TomlArena)* arena, int rootIdx) {
        reset();
        emitTableContents(arena, rootIdx, true);
        stats.bytesWritten = outLen;
        stats.validStructure = verifyTomlOutput();
    }
}
