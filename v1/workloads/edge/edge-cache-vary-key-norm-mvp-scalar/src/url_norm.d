module url_norm;

@nogc nothrow:

struct Slice {
    uint off;
    uint len;
}

struct QueryKV {
    Slice key;
    Slice val;
    bool hasEq;
}

pragma(inline, true)
ubyte toLowerAscii(ubyte c) {
    return (c >= 'A' && c <= 'Z') ? cast(ubyte)(c + 32) : c;
}

pragma(inline, true)
ubyte toUpperHex(ubyte nib) {
    return nib < 10 ? cast(ubyte)('0' + nib) : cast(ubyte)('A' + (nib - 10));
}

pragma(inline, true)
int hexVal(ubyte c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

pragma(inline, true)
bool isUnreserved(ubyte c) {
    if (c >= 'a' && c <= 'z') return true;
    if (c >= 'A' && c <= 'Z') return true;
    if (c >= '0' && c <= '9') return true;
    return c == '-' || c == '.' || c == '_' || c == '~';
}

int sliceCmp(const(ubyte)[] arena, Slice a, Slice b) {
    uint minLen = a.len < b.len ? a.len : b.len;
    for (uint i = 0; i < minLen; i++) {
        ubyte ca = arena[a.off + i];
        ubyte cb = arena[b.off + i];
        if (ca != cb) return ca < cb ? -1 : 1;
    }
    if (a.len == b.len) return 0;
    return a.len < b.len ? -1 : 1;
}

bool sliceEq(const(ubyte)[] arena, Slice a, const(char)[] lit) {
    if (a.len != lit.length) return false;
    for (uint i = 0; i < a.len; i++) {
        if (arena[a.off + i] != cast(ubyte)lit[i]) return false;
    }
    return true;
}

bool sliceStartsWithCI(const(ubyte)[] arena, Slice a, const(char)[] prefix) {
    if (a.len < prefix.length) return false;
    for (uint i = 0; i < prefix.length; i++) {
        if (toLowerAscii(arena[a.off + i]) != toLowerAscii(cast(ubyte)prefix[i])) return false;
    }
    return true;
}

bool isTrackingParam(const(ubyte)[] arena, Slice key) {
    if (sliceStartsWithCI(arena, key, "utm_")) return true;
    if (sliceEq(arena, key, "fbclid") || sliceEq(arena, key, "gclid") ||
        sliceEq(arena, key, "mc_cid") || sliceEq(arena, key, "mc_eid") ||
        sliceEq(arena, key, "_ga") || sliceEq(arena, key, "yclid")) {
        return true;
    }
    return false;
}

// Canonicalize percent-encoding into dst[cursor..], returning bytes written.
uint canonicalizePercent(const(ubyte)[] src, ubyte[] dst, uint cursor, bool plusAsSpace) {
    uint outLen = 0;
    size_t i = 0;
    while (i < src.length) {
        ubyte c = src[i];
        if (plusAsSpace && c == '+') {
            dst[cursor + outLen++] = '%';
            dst[cursor + outLen++] = '2';
            dst[cursor + outLen++] = '0';
            i++;
        } else if (c == '%' && i + 2 < src.length) {
            int h1 = hexVal(src[i + 1]);
            int h2 = hexVal(src[i + 2]);
            if (h1 >= 0 && h2 >= 0) {
                ubyte decoded = cast(ubyte)((h1 << 4) | h2);
                if (isUnreserved(decoded)) {
                    dst[cursor + outLen++] = decoded;
                } else {
                    dst[cursor + outLen++] = '%';
                    dst[cursor + outLen++] = toUpperHex(cast(ubyte)h1);
                    dst[cursor + outLen++] = toUpperHex(cast(ubyte)h2);
                }
                i += 3;
                continue;
            }
            dst[cursor + outLen++] = '%';
            dst[cursor + outLen++] = '2';
            dst[cursor + outLen++] = '5';
            i++;
        } else {
            dst[cursor + outLen++] = c;
            i++;
        }
    }
    return outLen;
}

// Normalize RFC 3986 path dot-segments and duplicate slashes in-place in dst.
uint normalizePath(const(ubyte)[] rawPath, ubyte[] scratch, ubyte[] dst, uint dstBase) {
    uint tmpLen = canonicalizePercent(rawPath, scratch, 0, false);
    if (tmpLen == 0) {
        dst[dstBase] = '/';
        return 1;
    }
    // Segment stack (up to 32 path segments)
    Slice[32] segs;
    uint segCount = 0;
    bool trailingSlash = (scratch[tmpLen - 1] == '/');

    uint i = 0;
    while (i < tmpLen) {
        while (i < tmpLen && scratch[i] == '/') i++;
        if (i >= tmpLen) break;
        uint start = i;
        while (i < tmpLen && scratch[i] != '/') i++;
        uint slen = i - start;
        if (slen == 1 && scratch[start] == '.') {
            // skip "."
        } else if (slen == 2 && scratch[start] == '.' && scratch[start + 1] == '.') {
            if (segCount > 0) segCount--;
        } else if (segCount < 32) {
            segs[segCount++] = Slice(start, slen);
        }
    }

    uint outLen = 0;
    if (segCount == 0) {
        dst[dstBase + outLen++] = '/';
        return outLen;
    }
    for (uint s = 0; s < segCount; s++) {
        dst[dstBase + outLen++] = '/';
        for (uint k = 0; k < segs[s].len; k++) {
            dst[dstBase + outLen++] = scratch[segs[s].off + k];
        }
    }
    if (trailingSlash && dst[dstBase + outLen - 1] != '/') {
        dst[dstBase + outLen++] = '/';
    }
    return outLen;
}

uint normalizeUrl(
    const(ubyte)[] rawUrl,
    ubyte[] arena,
    uint arenaBase,
    ubyte[] scratch,
) {
    uint cursor = arenaBase;

    // 1. Scheme
    size_t pos = 0;
    size_t schemeEnd = 0;
    for (size_t i = 0; i + 2 < rawUrl.length; i++) {
        if (rawUrl[i] == ':' && rawUrl[i + 1] == '/' && rawUrl[i + 2] == '/') {
            schemeEnd = i;
            break;
        }
    }
    bool isHttps = false;
    bool isHttp = false;
    if (schemeEnd > 0) {
        for (size_t i = 0; i < schemeEnd; i++) {
            ubyte lc = toLowerAscii(rawUrl[i]);
            arena[cursor++] = lc;
        }
        isHttps = (schemeEnd == 5 &&
            toLowerAscii(rawUrl[0]) == 'h' && toLowerAscii(rawUrl[1]) == 't' &&
            toLowerAscii(rawUrl[2]) == 't' && toLowerAscii(rawUrl[3]) == 'p' &&
            toLowerAscii(rawUrl[4]) == 's');
        isHttp = (schemeEnd == 4 &&
            toLowerAscii(rawUrl[0]) == 'h' && toLowerAscii(rawUrl[1]) == 't' &&
            toLowerAscii(rawUrl[2]) == 't' && toLowerAscii(rawUrl[3]) == 'p');
        arena[cursor++] = ':';
        arena[cursor++] = '/';
        arena[cursor++] = '/';
        pos = schemeEnd + 3;
    }

    // 2. Authority (host[:port]), stripping default :80/:443
    size_t authStart = pos;
    while (pos < rawUrl.length && rawUrl[pos] != '/' && rawUrl[pos] != '?' && rawUrl[pos] != '#') {
        pos++;
    }
    size_t colonPos = pos;
    for (size_t i = authStart; i < pos; i++) {
        if (rawUrl[i] == ':') colonPos = i;
    }
    for (size_t i = authStart; i < colonPos; i++) {
        arena[cursor++] = toLowerAscii(rawUrl[i]);
    }
    if (colonPos < pos) {
        size_t portLen = pos - (colonPos + 1);
        bool dropPort = (isHttp && portLen == 2 && rawUrl[colonPos + 1] == '8' && rawUrl[colonPos + 2] == '0') ||
                        (isHttps && portLen == 3 && rawUrl[colonPos + 1] == '4' && rawUrl[colonPos + 2] == '4' && rawUrl[colonPos + 3] == '3');
        if (!dropPort && portLen > 0) {
            for (size_t i = colonPos; i < pos; i++) {
                arena[cursor++] = rawUrl[i];
            }
        }
    }

    // 3. Path
    size_t pathStart = pos;
    while (pos < rawUrl.length && rawUrl[pos] != '?' && rawUrl[pos] != '#') {
        pos++;
    }
    uint pathWritten = normalizePath(rawUrl[pathStart .. pos], scratch, arena, cursor);
    cursor += pathWritten;

    // 4. Query string (drop fragment '#...', strip UTM/tracking params, sort pairs)
    if (pos < rawUrl.length && rawUrl[pos] == '?') {
        pos++;
        size_t qEnd = pos;
        while (qEnd < rawUrl.length && rawUrl[qEnd] != '#') qEnd++;

        QueryKV[64] kvs;
        uint kvCount = 0;
        uint qArenaCursor = 0;

        size_t p = pos;
        while (p < qEnd) {
            size_t itemStart = p;
            while (p < qEnd && rawUrl[p] != '&') p++;
            size_t itemEnd = p;
            if (p < qEnd && rawUrl[p] == '&') p++;
            if (itemEnd == itemStart) continue;

            size_t eqPos = itemEnd;
            for (size_t k = itemStart; k < itemEnd; k++) {
                if (rawUrl[k] == '=') {
                    eqPos = k;
                    break;
                }
            }
            bool hasEq = (eqPos < itemEnd);
            uint kLen = canonicalizePercent(rawUrl[itemStart .. eqPos], scratch, qArenaCursor, true);
            Slice kSlice = Slice(qArenaCursor, kLen);
            qArenaCursor += kLen;

            if (kLen == 0 || isTrackingParam(scratch, kSlice)) {
                continue;
            }

            uint vLen = 0;
            Slice vSlice = Slice(qArenaCursor, 0);
            if (hasEq) {
                vLen = canonicalizePercent(rawUrl[eqPos + 1 .. itemEnd], scratch, qArenaCursor, true);
                vSlice = Slice(qArenaCursor, vLen);
                qArenaCursor += vLen;
            }
            if (kvCount < 64) {
                kvs[kvCount++] = QueryKV(kSlice, vSlice, hasEq);
            }
        }

        // Insertion sort query pairs by (key, value)
        for (uint i = 1; i < kvCount; i++) {
            QueryKV keyItem = kvs[i];
            int j = cast(int)i - 1;
            while (j >= 0) {
                int cmp = sliceCmp(scratch, kvs[j].key, keyItem.key);
                if (cmp == 0) cmp = sliceCmp(scratch, kvs[j].val, keyItem.val);
                if (cmp <= 0) break;
                kvs[j + 1] = kvs[j];
                j--;
            }
            kvs[j + 1] = keyItem;
        }

        if (kvCount > 0) {
            arena[cursor++] = '?';
            for (uint i = 0; i < kvCount; i++) {
                if (i > 0) arena[cursor++] = '&';
                for (uint k = 0; k < kvs[i].key.len; k++) {
                    arena[cursor++] = scratch[kvs[i].key.off + k];
                }
                if (kvs[i].hasEq) {
                    arena[cursor++] = '=';
                    for (uint v = 0; v < kvs[i].val.len; v++) {
                        arena[cursor++] = scratch[kvs[i].val.off + v];
                    }
                }
            }
        }
    }

    return cursor - arenaBase;
}
