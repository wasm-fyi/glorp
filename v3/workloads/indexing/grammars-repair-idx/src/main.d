module main;

import types;
import corpus;
import repair;
import slp_index;

extern (C) ulong benchmark() {
    glorp_heap_reset();

    enum size_t CORPUS_CAP = 28672;
    ubyte* orig = cast(ubyte*)glorp_malloc(CORPUS_CAP);
    size_t origLen = generateCorpus(orig, CORPUS_CAP, 0x2E9A1800CAFE1234UL);

    SLPGrammar* g = repairCompress(orig, origLen, 8192);

    // Verify SLP root length matches corpus length
    ulong slpLen = g.rules[g.rootSym].len;
    ulong exactExtractOk = 0;
    ulong exactCharOk = 0;
    ulong rankOk = 0;
    ulong extractDigest = 14695981039346656037UL;

    if (slpLen == cast(ulong)origLen) {
        ubyte[256] scratch;
        ulong st = 0x9E3779B97F4A7C15UL;

        // 240 random substring extractions without full decompression + SIMD comparison
        for (int q = 0; q < 240; q++) {
            ulong sliceLen = 16 + (splitmix64(&st) % 192);
            if (sliceLen > slpLen) sliceLen = slpLen;
            ulong pos = splitmix64(&st) % (slpLen - sliceLen + 1);
            slpExtract(g, g.rootSym, pos, sliceLen, scratch.ptr);
            if (simd_verify_eq(scratch.ptr, orig + pos, cast(size_t)sliceLen) == 1) {
                exactExtractOk++;
            }
            ulong h = XXH64(scratch.ptr, cast(size_t)sliceLen, cast(ulong)q);
            extractDigest = (extractDigest ^ h) * 1099511628211UL;
        }

        // 512 random point character accesses
        for (int p = 0; p < 512; p++) {
            ulong pos = splitmix64(&st) % slpLen;
            ubyte ch = slpCharAt(g, g.rootSym, pos);
            if (ch == orig[pos]) {
                exactCharOk++;
            }
        }

        // 32 grammar-accelerated prefix rank queries vs SIMD byte counter
        for (int r = 1; r <= 32; r++) {
            ulong pos = (slpLen * cast(ulong)r) / 33UL;
            ulong slpCnt = slpRankBrace(g, g.rootSym, pos);
            ulong rawCnt = simd_count_byte(orig, cast(size_t)pos, cast(ubyte)'{');
            if (slpCnt == rawCnt) {
                rankOk++;
            }
        }
    }

    ulong[9] summary;
    summary[0] = cast(ulong)origLen;
    summary[1] = slpLen;
    summary[2] = cast(ulong)g.numRules;
    summary[3] = cast(ulong)g.reducedCount;
    summary[4] = cast(ulong)g.rules[g.rootSym].height;
    summary[5] = exactExtractOk;
    summary[6] = exactCharOk;
    summary[7] = rankOk;
    summary[8] = extractDigest ^ cast(ulong)g.rules[g.rootSym].hash32;

    return XXH64(summary.ptr, summary.sizeof, 0x519D00001234ABCDUL);
}
