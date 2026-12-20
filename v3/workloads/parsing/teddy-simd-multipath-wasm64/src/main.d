module main;

import simd_scan;
import patterns;
import corpus;

extern(C) @nogc nothrow:

__gshared TeddyScanner g_scanner;
__gshared TeddyScanner g_scannerCopy; // exercises bulk-memory struct copy
__gshared ubyte[CORPUS_BUF_CAP] g_buf;

private ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 0x100000001b3UL;
    }
    return h;
}

private ulong verifyParity(const(TeddyScanner)* sc, const(ubyte)* data, uint len) {
    MatchStats simdSt = scanTeddySimd(sc, data, len);
    MatchStats refSt = scanNaiveOracle(sc, data, len);
    if (simdSt.totalMatches != refSt.totalMatches) return 0xDEAD0001UL;
    if (simdSt.matchDigest != refSt.matchDigest) return 0xDEAD0002UL;
    ulong h = 0xcbf29ce484222325UL;
    h = fnv1a64(h, simdSt.totalMatches);
    h = fnv1a64(h, simdSt.simdCandidates);
    h = fnv1a64(h, simdSt.fpMismatches);
    h = fnv1a64(h, simdSt.matchDigest);
    return h;
}

private ulong runKat() {
    // 1. Chunk-boundary spanning match (bytes 14..18 cross 16-byte SIMD lane boundary)
    static immutable string edgeText = "0123456789abcdGET / HTTP/1.1\r\nHost: x";
    buildHttpPatterns(&g_scanner);
    g_scannerCopy = g_scanner; // triggers bulk-memory memcpy
    MatchStats st = scanTeddySimd(&g_scannerCopy, cast(const(ubyte)*) edgeText.ptr, cast(uint) edgeText.length);
    MatchStats rf = scanNaiveOracle(&g_scannerCopy, cast(const(ubyte)*) edgeText.ptr, cast(uint) edgeText.length);
    if (st.totalMatches != 3 || st.totalMatches != rf.totalMatches || st.matchDigest != rf.matchDigest) {
        return 0xDEAD0010UL;
    }

    // 2. Tail-only buffer (< 16 bytes)
    static immutable string shortText = "id=1,ok=2";
    buildJsonKeyPatterns(&g_scanner);
    st = scanTeddySimd(&g_scanner, cast(const(ubyte)*) shortText.ptr, cast(uint) shortText.length);
    rf = scanNaiveOracle(&g_scanner, cast(const(ubyte)*) shortText.ptr, cast(uint) shortText.length);
    if (st.totalMatches != 2 || st.matchDigest != rf.matchDigest) {
        return 0xDEAD0011UL;
    }

    return 0;
}

ulong benchmark() {
    ulong katErr = runKat();
    if (katErr != 0) return katErr;

    ulong h = 0xcbf29ce484222325UL;

    // 1. HTTP 12-pattern 3-byte Teddy
    buildHttpPatterns(&g_scanner);
    g_scannerCopy = g_scanner;
    uint len = generateHttpTraffic(&g_buf[0], CORPUS_BUF_CAP);
    ulong r1 = verifyParity(&g_scannerCopy, &g_buf[0], len);
    if ((r1 >> 16) == 0xDEADUL) return r1;
    h = fnv1a64(h, r1);

    // 2. JSON 24-pattern 2-byte Teddy
    buildJsonKeyPatterns(&g_scanner);
    g_scannerCopy = g_scanner;
    len = generateJsonStream(&g_buf[0], CORPUS_BUF_CAP);
    ulong r2 = verifyParity(&g_scannerCopy, &g_buf[0], len);
    if ((r2 >> 16) == 0xDEADUL) return r2;
    h = fnv1a64(h, r2);

    // 3. 64-pattern full-capacity Teddy (minLen=4 -> 3-byte Teddy)
    buildKeyword64Patterns(&g_scanner);
    g_scannerCopy = g_scanner;
    len = generateMixedCodeAndSql(&g_buf[0], CORPUS_BUF_CAP);
    ulong r3 = verifyParity(&g_scannerCopy, &g_buf[0], len);
    if ((r3 >> 16) == 0xDEADUL) return r3;
    h = fnv1a64(h, r3);

    // 4. 8-pattern 1-byte Teddy on token delimiters
    buildSingleCharMixedPatterns(&g_scanner);
    g_scannerCopy = g_scanner;
    len = generateSymbolTokens(&g_buf[0], CORPUS_BUF_CAP);
    ulong r4 = verifyParity(&g_scannerCopy, &g_buf[0], len);
    if ((r4 >> 16) == 0xDEADUL) return r4;
    h = fnv1a64(h, r4);

    return h;
}
