module patterns;

import simd_scan;

@nogc nothrow:

private void addStr(TeddyScanner* t, string s, ubyte id) {
    addPattern(t, cast(const(ubyte)*) s.ptr, cast(uint) s.length, id);
}

// 12-pattern HTTP/header security signature set (minLen = 3 -> 3-byte Teddy)
void buildHttpPatterns(TeddyScanner* t) {
    initTeddy(t);
    static immutable string[12] pats = [
        "GET", "POST", "HTTP/1.1", "User-Agent",
        "Host:", "Accept:", "Cookie:", "Authorization",
        "Bearer ", "Content-Type", "X-Forwarded", "keep-alive"
    ];
    foreach (idx, p; pats) {
        addStr(t, p, cast(ubyte)(idx + 1));
    }
    compileTeddy(t);
}

// 24-pattern JSON/API field set with short 2-byte keys (minLen = 2 -> 2-byte Teddy)
void buildJsonKeyPatterns(TeddyScanner* t) {
    initTeddy(t);
    static immutable string[24] pats = [
        "id", "ok", "ts", "op",
        "user", "role", "name", "type",
        "hash", "code", "size", "path",
        "token", "scope", "nonce", "route",
        "status", "method", "region", "tenant",
        "latency", "payload", "version", "headers"
    ];
    foreach (idx, p; pats) {
        addStr(t, p, cast(ubyte)(idx + 1));
    }
    compileTeddy(t);
}

// 64-pattern full capacity set (mixed 3..10 byte compiler/SQL/Wasm keywords)
void buildKeyword64Patterns(TeddyScanner* t) {
    initTeddy(t);
    static immutable string[64] pats = [
        "SELECT", "FROM", "WHERE", "JOIN", "GROUP", "ORDER", "LIMIT", "INSERT",
        "UPDATE", "DELETE", "CREATE", "TABLE", "INDEX", "VALUES", "HAVING", "OFFSET",
        "module", "func", "param", "result", "local", "global", "memory", "export",
        "import", "block", "loop", "br_if", "call", "return", "i32.add", "i64.mul",
        "struct", "enum", "union", "const", "static", "extern", "inline", "switch",
        "while", "break", "continue", "sizeof", "alignof", "typedef", "volatile", "restrict",
        "fnv1a", "sha256", "blake3", "chacha", "x25519", "ed25519", "poly1305", "crc32c",
        "simd128", "swizzle", "bitmask", "shufflev", "v128.load", "bulk_mem", "sign_ext", "wasm2"
    ];
    foreach (idx, p; pats) {
        addStr(t, p, cast(ubyte)(idx + 1));
    }
    compileTeddy(t);
}

// 8-pattern 1-byte minimal-length set (tests 1-byte Teddy path + overlapping hits)
void buildSingleCharMixedPatterns(TeddyScanner* t) {
    initTeddy(t);
    static immutable string[8] pats = [
        "@", "$", "==", "!=", "::", "->", "=>", "/*"
    ];
    foreach (idx, p; pats) {
        addStr(t, p, cast(ubyte)(idx + 1));
    }
    compileTeddy(t);
}
