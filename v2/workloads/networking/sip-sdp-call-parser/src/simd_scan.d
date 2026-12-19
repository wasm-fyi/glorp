module simd_scan;

import core.simd;
import ldc.simd;

@nogc nothrow:

struct StrSlice {
    const(ubyte)* ptr;
    uint len;
}

pragma(inline, true)
ulong fnv64(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

uint hashSlice(StrSlice s) {
    uint h = 2166136261u;
    foreach (i; 0 .. s.len) {
        h = (h ^ s.ptr[i]) * 16777619u;
    }
    return h == 0 ? 1u : h;
}

uint hashSliceLower(StrSlice s) {
    uint h = 2166136261u;
    foreach (i; 0 .. s.len) {
        ubyte c = s.ptr[i];
        if (c >= 'A' && c <= 'Z') c += 32;
        h = (h ^ c) * 16777619u;
    }
    return h == 0 ? 1u : h;
}

pragma(inline, true)
ubyte toLowerAscii(ubyte c) {
    return (c >= 'A' && c <= 'Z') ? cast(ubyte)(c + 32) : c;
}

bool eqAscii(StrSlice a, const(char)* lit, uint litLen) {
    if (a.len != litLen) return false;
    foreach (i; 0 .. litLen) {
        if (a.ptr[i] != cast(ubyte)lit[i]) return false;
    }
    return true;
}

bool eqCaseSlice(StrSlice a, StrSlice b) {
    if (a.len != b.len) return false;
    foreach (i; 0 .. a.len) {
        if (toLowerAscii(a.ptr[i]) != toLowerAscii(b.ptr[i])) return false;
    }
    return true;
}

bool eqCaseLit(StrSlice a, const(char)* lit, uint litLen) {
    if (a.len != litLen) return false;
    foreach (i; 0 .. litLen) {
        if (toLowerAscii(a.ptr[i]) != toLowerAscii(cast(ubyte)lit[i])) return false;
    }
    return true;
}

bool startsWithCase(StrSlice a, const(char)* lit, uint litLen) {
    if (a.len < litLen) return false;
    foreach (i; 0 .. litLen) {
        if (toLowerAscii(a.ptr[i]) != toLowerAscii(cast(ubyte)lit[i])) return false;
    }
    return true;
}

StrSlice trimWs(StrSlice s) {
    uint b = 0;
    uint e = s.len;
    while (b < e && (s.ptr[b] == ' ' || s.ptr[b] == '\t' || s.ptr[b] == '\r' || s.ptr[b] == '\n')) b++;
    while (e > b && (s.ptr[e - 1] == ' ' || s.ptr[e - 1] == '\t' || s.ptr[e - 1] == '\r' || s.ptr[e - 1] == '\n')) e--;
    return StrSlice(s.ptr + b, e - b);
}

uint parseUint(StrSlice s, out bool ok) {
    if (s.len == 0) { ok = false; return 0; }
    uint v = 0;
    foreach (i; 0 .. s.len) {
        ubyte c = s.ptr[i];
        if (c < '0' || c > '9') { ok = false; return 0; }
        v = v * 10 + (c - '0');
    }
    ok = true;
    return v;
}

/// SIMD128 byte scan for `target` over `[p .. p + len)`. Returns offset or -1.
int simdFindByte(const(ubyte)* p, uint len, ubyte target) {
    ubyte16 needle = target;
    uint i = 0;
    while (i + 16 <= len) {
        ubyte16 v = loadUnaligned!ubyte16(p + i);
        byte16 eq = equalMask!ubyte16(v, needle);
        uint4 w = cast(uint4) eq;
        if ((w[0] | w[1] | w[2] | w[3]) != 0) {
            foreach (k; 0 .. 16) {
                if (p[i + k] == target) return cast(int)(i + k);
            }
        }
        i += 16;
    }
    while (i < len) {
        if (p[i] == target) return cast(int)i;
        i++;
    }
    return -1;
}

/// SIMD128 scan for `\r\n\r\n` SIP header/body boundary. Returns offset immediately after `\r\n\r\n`, or -1.
int simdFindHeaderEnd(const(ubyte)* p, uint len) {
    ubyte16 cr = '\r';
    uint i = 0;
    while (i + 16 <= len) {
        ubyte16 v = loadUnaligned!ubyte16(p + i);
        byte16 eq = equalMask!ubyte16(v, cr);
        uint4 w = cast(uint4) eq;
        if ((w[0] | w[1] | w[2] | w[3]) != 0) {
            foreach (k; 0 .. 16) {
                uint pos = i + k;
                if (pos + 3 < len && p[pos] == '\r' && p[pos + 1] == '\n' && p[pos + 2] == '\r' && p[pos + 3] == '\n') {
                    return cast(int)(pos + 4);
                }
            }
        }
        i += 16;
    }
    while (i + 3 < len) {
        if (p[i] == '\r' && p[i + 1] == '\n' && p[i + 2] == '\r' && p[i + 3] == '\n') {
            return cast(int)(i + 4);
        }
        i++;
    }
    return -1;
}
