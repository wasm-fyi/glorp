module corpus;

@nogc nothrow:

enum uint CORPUS_BUF_CAP = 8192;

private uint xorshift32(uint* state) {
    uint x = *state;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    *state = x;
    return x;
}

private uint appendBytes(ubyte* dst, uint pos, uint cap, const(ubyte)* src, uint len) {
    for (uint i = 0; i < len && pos < cap; i++) {
        dst[pos++] = src[i];
    }
    return pos;
}

private uint appendStr(ubyte* dst, uint pos, uint cap, string s) {
    return appendBytes(dst, pos, cap, cast(const(ubyte)*) s.ptr, cast(uint) s.length);
}

uint generateHttpTraffic(ubyte* buf, uint cap) {
    static immutable string[8] lines = [
        "GET /api/v2/items?limit=20 HTTP/1.1\r\nHost: edge.wasm.fyi\r\nAccept: application/json\r\n",
        "POST /auth/token HTTP/1.1\r\nUser-Agent: glorp-client/2.0\r\nContent-Type: application/json\r\n",
        "Authorization: Bearer tok_98123_abc\r\nX-Forwarded-For: 10.2.3.4\r\nConnection: keep-alive\r\n\r\n",
        "Cookie: sid=00ffaa88; theme=dark\r\nAccept: */*\r\nUser-Agent: curl/8.7.1\r\n\r\n",
        "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nConnection: keep-alive\r\nX-Cache: MISS\r\n\r\n",
        "GET /healthz HTTP/1.1\r\nHost: localhost\r\nAccept: text/html\r\n\r\n",
        "POST /telemetry/batch HTTP/1.1\r\nAuthorization: Bearer eyJhbGciOi\r\nContent-Length: 512\r\n\r\n",
        "DELETE /sessions/42 HTTP/1.1\r\nHost: auth.internal\r\nCookie: csrf=7711\r\n\r\n"
    ];
    uint rng = 0x13579BDFu;
    uint pos = 0;
    while (pos + 128 < cap) {
        uint idx = xorshift32(&rng) & 7u;
        pos = appendStr(buf, pos, cap, lines[idx]);
    }
    return pos;
}

uint generateJsonStream(ubyte* buf, uint cap) {
    static immutable string[6] recs = [
        "{\"id\":1042,\"ok\":true,\"ts\":17100022,\"op\":\"PUT\",\"user\":\"alice\",\"role\":\"admin\",\"latency\":12},",
        "{\"name\":\"worker-9\",\"type\":\"wasm2\",\"hash\":\"deadbeef\",\"code\":200,\"size\":4096,\"path\":\"/v2/run\"},",
        "{\"token\":\"tk_881\",\"scope\":\"read\",\"nonce\":9911,\"route\":\"/users/:id\",\"status\":\"active\"},",
        "{\"method\":\"POST\",\"region\":\"us-west\",\"tenant\":\"acme\",\"payload\":\"abc\",\"version\":3,\"headers\":{}},",
        "{\"ok\":false,\"code\":429,\"id\":77,\"ts\":17100099,\"latency\":450,\"path\":\"/slow/query\"},",
        "{\"op\":\"GET\",\"route\":\"/metrics\",\"status\":\"ok\",\"version\":2,\"size\":128,\"user\":\"bob\"},"
    ];
    uint rng = 0x2468ACE1u;
    uint pos = 0;
    buf[pos++] = '[';
    while (pos + 140 < cap) {
        uint idx = xorshift32(&rng) % 6u;
        pos = appendStr(buf, pos, cap, recs[idx]);
    }
    if (pos < cap) buf[pos++] = ']';
    return pos;
}

uint generateMixedCodeAndSql(ubyte* buf, uint cap) {
    static immutable string[8] frags = [
        "SELECT id, name FROM users WHERE status = 1 ORDER BY id LIMIT 32; ",
        "(module (func $add (param i32 i32) (result i32) local.get 0 local.get 1 i32.add)) ",
        "INSERT INTO metrics VALUES (10, 20, 30); UPDATE items SET count = 5; ",
        "struct Node { uint id; inline ubyte* ptr; }; switch (op) { case 1: break; } ",
        "fnv1a blake3 sha256 chacha x25519 ed25519 poly1305 crc32c ",
        "simd128 swizzle bitmask shufflev v128.load bulk_mem sign_ext wasm2 ",
        "(block $b (loop $l local.get 0 br_if $l)) export \"benchmark\" import \"env\" ",
        "CREATE TABLE logs (ts INT, msg TEXT); CREATE INDEX idx_ts ON logs(ts); "
    ];
    uint rng = 0xCAFEBABEu;
    uint pos = 0;
    while (pos + 110 < cap) {
        uint idx = xorshift32(&rng) & 7u;
        pos = appendStr(buf, pos, cap, frags[idx]);
    }
    return pos;
}

uint generateSymbolTokens(ubyte* buf, uint cap) {
    static immutable string[6] toks = [
        "fn foo(x: @int, $y) -> Result { if a == b && c != d { return x => a::b; } } /* ok */ ",
        "let z = $ptr->next; while i != 0 { val == 1; /* loop */ } ",
        "impl Foo::Bar { fn run(&self) -> @u32 { self->id => $out } } ",
        "/* header */ a::b::c == d::e::f != g => $res @attr ",
        "match x { 0 => a->b, 1 => c::d, _ => @err } ",
        "/* end */ $tail == 0 && $head != 0 -> done "
    ];
    uint rng = 0x9E3779B9u;
    uint pos = 0;
    while (pos + 110 < cap) {
        uint idx = xorshift32(&rng) % 6u;
        pos = appendStr(buf, pos, cap, toks[idx]);
    }
    return pos;
}
