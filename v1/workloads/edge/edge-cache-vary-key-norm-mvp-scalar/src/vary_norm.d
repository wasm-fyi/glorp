module vary_norm;

import url_norm;

@nogc nothrow:

struct HeaderKV {
    const(char)[] name;
    const(char)[] value;
}

pragma(inline, true)
bool isOws(ubyte c) {
    return c == ' ' || c == '\t';
}

private uint writeLowerTrimmed(const(ubyte)[] src, ubyte[] dst, uint cursor) {
    size_t s = 0;
    size_t e = src.length;
    while (s < e && isOws(src[s])) s++;
    while (e > s && isOws(src[e - 1])) e--;
    uint outLen = 0;
    bool prevSpace = false;
    for (size_t i = s; i < e; i++) {
        ubyte c = src[i];
        if (isOws(c)) {
            if (!prevSpace) {
                dst[cursor + outLen++] = ' ';
                prevSpace = true;
            }
        } else {
            dst[cursor + outLen++] = toLowerAscii(c);
            prevSpace = false;
        }
    }
    return outLen;
}

// Canonicalize Accept-Encoding into priority-ordered supported encodings: br, zstd, gzip, identity
private uint normalizeAcceptEncoding(const(ubyte)[] raw, ubyte[] dst, uint cursor) {
    bool hasBr = false;
    bool hasZstd = false;
    bool hasGzip = false;
    bool hasIdentity = false;

    size_t p = 0;
    while (p < raw.length) {
        while (p < raw.length && (isOws(raw[p]) || raw[p] == ',')) p++;
        if (p >= raw.length) break;
        size_t end = p;
        while (end < raw.length && raw[end] != ',') end++;

        size_t semi = end;
        for (size_t k = p; k < end; k++) {
            if (raw[k] == ';') {
                semi = k;
                break;
            }
        }
        // Check if q=0
        bool qZero = false;
        if (semi < end) {
            for (size_t k = semi + 1; k + 2 < end; k++) {
                if (toLowerAscii(raw[k]) == 'q' && raw[k + 1] == '=' && raw[k + 2] == '0') {
                    // check not 0.something nonzero
                    bool nonzero = false;
                    for (size_t m = k + 3; m < end; m++) {
                        if (raw[m] >= '1' && raw[m] <= '9') nonzero = true;
                    }
                    if (!nonzero) qZero = true;
                }
            }
        }
        size_t tokEnd = semi;
        while (tokEnd > p && isOws(raw[tokEnd - 1])) tokEnd--;
        size_t tokLen = tokEnd - p;
        if (!qZero && tokLen > 0) {
            if (tokLen == 2 && toLowerAscii(raw[p]) == 'b' && toLowerAscii(raw[p + 1]) == 'r') {
                hasBr = true;
            } else if (tokLen == 4 && toLowerAscii(raw[p]) == 'z' && toLowerAscii(raw[p + 1]) == 's' &&
                       toLowerAscii(raw[p + 2]) == 't' && toLowerAscii(raw[p + 3]) == 'd') {
                hasZstd = true;
            } else if (tokLen == 4 && toLowerAscii(raw[p]) == 'g' && toLowerAscii(raw[p + 1]) == 'z' &&
                       toLowerAscii(raw[p + 2]) == 'i' && toLowerAscii(raw[p + 3]) == 'p') {
                hasGzip = true;
            } else if (tokLen == 8 && toLowerAscii(raw[p]) == 'i' && toLowerAscii(raw[p + 1]) == 'd') {
                hasIdentity = true;
            }
        }
        p = end + 1;
    }

    uint outLen = 0;
    void appendTok(const(char)[] t) {
        if (outLen > 0) dst[cursor + outLen++] = ',';
        foreach (ch; t) dst[cursor + outLen++] = cast(ubyte)ch;
    }
    if (hasBr) appendTok("br");
    if (hasZstd) appendTok("zstd");
    if (hasGzip) appendTok("gzip");
    if (hasIdentity) appendTok("identity");
    if (outLen == 0) appendTok("identity");
    return outLen;
}

uint normalizeVarySubset(
    const(char)[] varyHeader,
    const(HeaderKV)[] reqHeaders,
    ubyte[] arena,
    uint arenaBase,
    ubyte[] scratch,
) {
    Slice[16] varyNames;
    uint varyCount = 0;
    uint sCursor = 0;

    size_t p = 0;
    while (p < varyHeader.length) {
        while (p < varyHeader.length && (isOws(cast(ubyte)varyHeader[p]) || varyHeader[p] == ',')) p++;
        if (p >= varyHeader.length) break;
        size_t start = p;
        while (p < varyHeader.length && varyHeader[p] != ',') p++;
        size_t end = p;
        while (end > start && isOws(cast(ubyte)varyHeader[end - 1])) end--;
        if (end > start && varyCount < 16) {
            uint startOff = sCursor;
            for (size_t i = start; i < end; i++) {
                scratch[sCursor++] = toLowerAscii(cast(ubyte)varyHeader[i]);
            }
            Slice cand = Slice(startOff, cast(uint)(sCursor - startOff));
            bool dup = false;
            for (uint d = 0; d < varyCount; d++) {
                if (sliceCmp(scratch, varyNames[d], cand) == 0) {
                    dup = true;
                    break;
                }
            }
            if (!dup) varyNames[varyCount++] = cand;
        }
    }

    // Sort vary header names lexicographically
    for (uint i = 1; i < varyCount; i++) {
        Slice keyItem = varyNames[i];
        int j = cast(int)i - 1;
        while (j >= 0 && sliceCmp(scratch, varyNames[j], keyItem) > 0) {
            varyNames[j + 1] = varyNames[j];
            j--;
        }
        varyNames[j + 1] = keyItem;
    }

    uint cursor = arenaBase;
    for (uint i = 0; i < varyCount; i++) {
        Slice vn = varyNames[i];
        arena[cursor++] = '|';
        for (uint k = 0; k < vn.len; k++) {
            arena[cursor++] = scratch[vn.off + k];
        }
        arena[cursor++] = '=';

        // Find matching request header (case-insensitive)
        const(ubyte)[] matchedVal = null;
        foreach (hdr; reqHeaders) {
            if (hdr.name.length == vn.len) {
                bool eq = true;
                for (uint k = 0; k < vn.len; k++) {
                    if (toLowerAscii(cast(ubyte)hdr.name[k]) != scratch[vn.off + k]) {
                        eq = false;
                        break;
                    }
                }
                if (eq) {
                    matchedVal = cast(const(ubyte)[])hdr.value;
                    break;
                }
            }
        }
        if (matchedVal.length > 0) {
            if (sliceEq(scratch, vn, "accept-encoding")) {
                cursor += normalizeAcceptEncoding(matchedVal, arena, cursor);
            } else {
                cursor += writeLowerTrimmed(matchedVal, arena, cursor);
            }
        }
    }
    return cursor - arenaBase;
}
