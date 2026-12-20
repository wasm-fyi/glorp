module main;

import thrift_compact;
import parquet_types;
import parquet_codec;
import corpus;

extern(C) @nogc nothrow:

// Static arenas (never placed on Wasm stack!)
private __gshared FileMetaData gOrigMeta;
private __gshared FileMetaData gDecMeta;
private __gshared ubyte[65536] gWireA;
private __gshared ubyte[65536] gWireB;
private __gshared ubyte[4096]  gPageWireA;
private __gshared ubyte[4096]  gPageWireB;
private __gshared PageHeader   gOrigPage;
private __gshared PageHeader   gDecPage;
private __gshared OffsetIndex  gOrigOi;
private __gshared OffsetIndex  gDecOi;
private __gshared LeafColumnDescriptor[MAX_COLS_PER_RG] gLeaves;

private ulong mix64(ulong acc, ulong v) {
    ulong x = (acc ^ v) + 0x9e3779b97f4a7c15UL;
    x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9UL;
    x = (x ^ (x >> 27)) * 0x94d049bb133111ebUL;
    return x ^ (x >> 31);
}

private ulong fnv64(const(ubyte)* data, uint len) {
    ulong h = 0xcbf29ce484222325UL;
    for (uint i = 0; i < len; i++) {
        h ^= cast(ulong)data[i];
        h *= 0x100000001b3UL;
    }
    return h;
}

private bool eqBytes(const(ubyte)* a, const(ubyte)* b, uint n) {
    for (uint i = 0; i < n; i++) {
        if (a[i] != b[i]) return false;
    }
    return true;
}

// Verify forward-compatibility: inject an unknown nested struct + map + double + list
// at field IDs 25..28 into a PageHeader wire message and verify decoder skips them cleanly.
private bool verifyForwardCompatSkip(ulong* acc) {
    TCompactWriter w;
    tcWriterInit(&w, &gPageWireA[0], 4096);
    tcWriteStructBegin(&w);
    tcWriteI32Field(&w, 1, PQ_PAGE_DICTIONARY_PAGE);
    tcWriteI32Field(&w, 2, 16384);
    tcWriteI32Field(&w, 3, 9200);
    // Inject unknown field 25 (triggers long-form delta=0 + zigzag i16=25!): nested struct with map & double
    tcWriteFieldHeader(&w, 25, CT_STRUCT);
    tcWriteStructBegin(&w);
    tcWriteFieldHeader(&w, 1, CT_DOUBLE);
    tcWriteDouble(&w, 3.141592653589793);
    tcWriteFieldHeader(&w, 2, CT_MAP);
    tcWriteMapBegin(&w, CT_I32, CT_BINARY, 2);
    tcWriteI32(&w, 101);
    ubyte[4] tagA = ['a', 'b', 'c', 'd'];
    tcWriteBinary(&w, &tagA[0], 4);
    tcWriteI32(&w, -202);
    ubyte[3] tagB = ['x', 'y', 'z'];
    tcWriteBinary(&w, &tagB[0], 3);
    tcWriteBoolField(&w, 3, true);
    tcWriteStructEnd(&w);
    // Now jump back to valid field 7 (negative delta -> long-form field header!)
    tcWriteFieldHeader(&w, 7, CT_STRUCT);
    tcWriteStructBegin(&w);
    tcWriteI32Field(&w, 1, 512);
    tcWriteI32Field(&w, 2, PQ_ENC_PLAIN);
    tcWriteBoolField(&w, 3, true);
    tcWriteStructEnd(&w);
    tcWriteStructEnd(&w);

    if (w.overflow) return false;

    TCompactReader r;
    tcReaderInit(&r, &gPageWireA[0], w.pos);
    decodePageHeader(&r, &gDecPage);
    if (r.err || r.pos != w.pos) return false;
    if (gDecPage.type != PQ_PAGE_DICTIONARY_PAGE) return false;
    if (gDecPage.uncompressedPageSize != 16384 || gDecPage.compressedPageSize != 9200) return false;
    if (!gDecPage.hasDict || gDecPage.dict.numValues != 512 || !gDecPage.dict.isSorted) return false;

    *acc = mix64(*acc, fnv64(&gPageWireA[0], w.pos));
    return true;
}

ulong benchmark() {
    ulong acc = 0x510e527fade682d1UL;
    ulong rng = 0x9b05688c2b3e6c1fUL;

    // 1. Verify Thrift Compact unknown-field skipping + long-form delta headers
    if (!verifyForwardCompatSkip(&acc)) {
        return 0xDEAD0001UL;
    }

    // 2. Full encode -> decode -> bit-exact re-encode -> Dremel schema reconstruction ->
    //    statistics predicate pushdown -> page header & offset index verification across 8 files
    for (int v = 0; v < 8; v++) {
        buildParquetFileMetaData(&gOrigMeta, v, &rng);

        // Encode PAR1-framed FileMetaData footer
        uint lenA = writeParquetFooterFramed(&gWireA[0], 65536, &gOrigMeta);
        if (lenA == 0) return 0xDEAD0002UL | cast(ulong)v;

        // Decode PAR1-framed footer back into gDecMeta
        if (!readParquetFooterFramed(&gWireA[0], lenA, &gDecMeta)) {
            return 0xDEAD0003UL | cast(ulong)v;
        }

        // Re-encode decoded FileMetaData and assert bit-exact Thrift wire identity
        uint lenB = writeParquetFooterFramed(&gWireB[0], 65536, &gDecMeta);
        if (lenA != lenB || !eqBytes(&gWireA[0], &gWireB[0], lenA)) {
            return 0xDEAD0004UL | cast(ulong)v;
        }

        acc = mix64(acc, cast(ulong)lenA);
        acc = mix64(acc, fnv64(&gWireA[0], lenA));
        acc = mix64(acc, cast(ulong)gDecMeta.numRows);

        // Reconstruct Dremel leaf schema tree (paths, maxDefLevel, maxRepLevel)
        uint leafCnt = reconstructDremelLeaves(&gDecMeta, &gLeaves[0], MAX_COLS_PER_RG);
        if (leafCnt != 10) return 0xDEAD0005UL | cast(ulong)leafCnt;
        for (uint l = 0; l < leafCnt; l++) {
            ulong desc = (cast(ulong)gLeaves[l].physicalType << 32) |
                         (cast(ulong)gLeaves[l].maxDefLevel << 16) |
                         cast(ulong)gLeaves[l].maxRepLevel;
            acc = mix64(acc, desc ^ gLeaves[l].pathHash);
        }

        // Run min-max statistics predicate pushdown pruning across row groups
        uint s1 = pruneRowGroupsByInt64Range(&gDecMeta, 0, 1200000L, 2600000L);
        uint s2 = pruneRowGroupsByInt64Range(&gDecMeta, 1, 1700172800000L, 1700345600000L);
        uint s3 = pruneRowGroupsByInt64Range(&gDecMeta, 2, -1000000L, 10000000L); // RG 3 is all-null -> pruned!
        if (s3 != 4) return 0xDEAD0006UL | cast(ulong)s3;
        acc = mix64(acc, (cast(ulong)s1 << 16) | (cast(ulong)s2 << 8) | cast(ulong)s3);

        // Encode, decode, and verify bit-exact round-trip of 30 PageHeaders (Dict, DataV1, DataV2)
        immutable int[3] pageKinds = [PQ_PAGE_DICTIONARY_PAGE, PQ_PAGE_DATA_PAGE, PQ_PAGE_DATA_PAGE_V2];
        for (int p = 0; p < 30; p++) {
            buildPageHeaderSample(&gOrigPage, pageKinds[p % 3], p + v * 30, &rng);
            TCompactWriter pwA;
            tcWriterInit(&pwA, &gPageWireA[0], 4096);
            encodePageHeader(&pwA, &gOrigPage);
            if (pwA.overflow) return 0xDEAD0007UL;

            TCompactReader pr;
            tcReaderInit(&pr, &gPageWireA[0], pwA.pos);
            decodePageHeader(&pr, &gDecPage);
            if (pr.err || pr.pos != pwA.pos) return 0xDEAD0008UL;

            TCompactWriter pwB;
            tcWriterInit(&pwB, &gPageWireB[0], 4096);
            encodePageHeader(&pwB, &gDecPage);
            if (pwB.overflow || pwA.pos != pwB.pos || !eqBytes(&gPageWireA[0], &gPageWireB[0], pwA.pos)) {
                return 0xDEAD0009UL;
            }
            acc = mix64(acc, fnv64(&gPageWireA[0], pwA.pos));
        }

        // Encode, decode, and verify bit-exact round-trip of OffsetIndex
        buildOffsetIndexSample(&gOrigOi, v, &rng);
        TCompactWriter owA;
        tcWriterInit(&owA, &gPageWireA[0], 4096);
        encodeOffsetIndex(&owA, &gOrigOi);
        if (owA.overflow) return 0xDEAD000AUL;

        TCompactReader ordr;
        tcReaderInit(&ordr, &gPageWireA[0], owA.pos);
        decodeOffsetIndex(&ordr, &gDecOi);
        if (ordr.err || ordr.pos != owA.pos) return 0xDEAD000BUL;

        TCompactWriter owB;
        tcWriterInit(&owB, &gPageWireB[0], 4096);
        encodeOffsetIndex(&owB, &gDecOi);
        if (owB.overflow || owA.pos != owB.pos || !eqBytes(&gPageWireA[0], &gPageWireB[0], owA.pos)) {
            return 0xDEAD000CUL;
        }
        acc = mix64(acc, fnv64(&gPageWireA[0], owA.pos));
    }

    return acc;
}
