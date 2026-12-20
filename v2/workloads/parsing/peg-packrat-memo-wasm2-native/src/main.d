module main;

import memo;
import peg;
import grammars;

@nogc nothrow:

extern(C) void* memset(void* dst, int val, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte c = cast(ubyte)val;
    for (size_t i = 0; i < n; i++) d[i] = c;
    return dst;
}

extern(C) void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

extern(C) size_t strlen(const(char)* s) {
    size_t n = 0;
    while (s[n] != '\0') n++;
    return n;
}

private ulong mix64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

private PegGrammar gGrammar;
private MemoTable gMemo;
private ParseEngine gEngine;
private char[512] gBuf;

private immutable char* KAT_DSL_1 =
`# Packrat PEG config with keyword-boundary predicates
let letter_count = 42;
let true_flag = false;
let null_val = null;
let server = {
  host: "wasm.fyi",
  ports: [80, 443, 8080],
  meta: {
    "nested-key": -12.75,
    tags: ["peg", "packrat", "memo \"ok\""]
  }
};
`;

private immutable char* CORPUS_DSL_2 =
`# Second DSL document testing nested arrays/objects and lookahead
let config = {
  mode: "strict",
  levels: [1, 2, [3, 4, [5, 6]]],
  flags: { enabled: true, retries: 3, fallback: null }
};
let let_var = config;
let final = [100, -0.5, "done", true_story];
`;

private int buildAnBnCn(int na, int nb, int nc) {
    int p = 0;
    for (int i = 0; i < na; i++) gBuf[p++] = 'a';
    for (int i = 0; i < nb; i++) gBuf[p++] = 'b';
    for (int i = 0; i < nc; i++) gBuf[p++] = 'c';
    gBuf[p] = '\0';
    return p;
}

extern(C) ulong benchmark() {
    ulong digest = 14695981039346656037UL;

    // 1. Context-sensitive a^n b^n c^n test using & and ! lookahead predicates
    buildAnBnCnGrammar(&gGrammar);
    for (int n = 1; n <= 16; n++) {
        int ln = buildAnBnCn(n, n, n);
        auto r = pegParse(&gEngine, &gGrammar, &gMemo, 0, gBuf.ptr, ln);
        if (!r.ok || r.pos != ln) {
            return 0xDEAD0001UL + cast(ulong)n;
        }
        digest = mix64(digest, r.hash ^ gMemo.hits ^ (cast(ulong)gEngine.predAndCount << 16));

        // Negative checks: a^n b^(n+1) c^n and a^n b^n c^(n+1) MUST fail
        int lnBad1 = buildAnBnCn(n, n + 1, n);
        auto rb1 = pegParse(&gEngine, &gGrammar, &gMemo, 0, gBuf.ptr, lnBad1);
        if (rb1.ok) return 0xDEAD0020UL + cast(ulong)n;

        int lnBad2 = buildAnBnCn(n, n, n + 1);
        auto rb2 = pegParse(&gEngine, &gGrammar, &gMemo, 0, gBuf.ptr, lnBad2);
        if (rb2.ok) return 0xDEAD0040UL + cast(ulong)n;
    }

    // 2. Linear-time Packrat memoization stress test (would blow up exponentially without memo)
    buildBacktrackStressGrammar(&gGrammar);
    for (int len = 10; len <= 40; len += 5) {
        for (int i = 0; i < len; i++) gBuf[i] = 'a';
        gBuf[len] = '!';
        gBuf[len + 1] = '\0';
        auto rs = pegParse(&gEngine, &gGrammar, &gMemo, 0, gBuf.ptr, len + 1);
        if (!rs.ok || rs.pos != len + 1 || gMemo.hits == 0 || gEngine.steps > 2000) {
            return 0xDEAD0080UL + cast(ulong)len;
        }
        digest = mix64(digest, rs.hash ^ (cast(ulong)gMemo.hits << 32) ^ gEngine.steps);
    }

    // 3. Full JSON/DSL PEG grammar with keyword-boundary lookahead & AST construction
    buildConfigDslGrammar(&gGrammar);
    const(char)*[2] docs = [KAT_DSL_1, CORPUS_DSL_2];
    for (int round = 0; round < 16; round++) {
        const(char)* doc = docs[round & 1];
        int dlen = cast(int)strlen(doc);
        auto rd = pegParse(&gEngine, &gGrammar, &gMemo, 0, doc, dlen);
        if (!rd.ok || rd.pos != dlen || gEngine.astCount < 20) {
            return 0xDEAD0100UL + cast(ulong)round;
        }
        digest = mix64(digest, rd.hash);
        digest = mix64(digest, (cast(ulong)gEngine.astCount << 32) ^ (cast(ulong)gMemo.hits << 16) ^ gEngine.predNotCount);
    }

    return digest;
}
