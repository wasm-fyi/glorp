module reader;

import orc_types;
import protobuf;
import rlev2;
import bloom;
import orc_chunk;
import stripe;

struct OrcReadReport {
    bool ok;
    uint errCode;
    ulong stripesDecoded;
    ulong totalRowsDecoded;
    ulong fullScanHash;
    ulong prunedRowGroups;
    ulong scannedRowGroups;
    ulong queryMatchedRows;
    ulong querySumCents;
}

@nogc nothrow OrcReadReport readAndVerifyOrcFile(
    const(ubyte)* data,
    size_t len,
    ref const OrcWriteSummary expected
) {
    OrcReadReport rep;
    memset(&rep, 0, OrcReadReport.sizeof);

    if (len < 16) { rep.errCode = 1; return rep; }
    if (data[0] != 'O' || data[1] != 'R' || data[2] != 'C') { rep.errCode = 2; return rep; }

    // 1. Parse final 1-byte PostScript length & PostScript Protobuf
    ubyte psLen = data[len - 1];
    if (cast(size_t) psLen + 1 >= len) { rep.errCode = 3; return rep; }
    const(ubyte)* psPtr = data + (len - 1 - psLen);

    ulong footerLen = 0;
    uint compKind = 0;
    bool magicOk = false;

    PbReader psr;
    psr.init(psPtr, psLen);
    while (!psr.eof()) {
        uint f;
        WireType wt;
        if (!psr.readTag(f, wt)) { rep.errCode = 101; return rep; }
        if (f == 1 && wt == WireType.VARINT) {
            if (!psr.readVarint(footerLen)) { rep.errCode = 102; return rep; }
        } else if (f == 2 && wt == WireType.VARINT) {
            ulong ck;
            if (!psr.readVarint(ck)) { rep.errCode = 103; return rep; }
            compKind = cast(uint) ck;
        } else if (f == 8000 && wt == WireType.LEN_DELIM) {
            const(ubyte)* mp;
            size_t mn;
            if (!psr.readBytes(mp, mn)) { rep.errCode = 104; return rep; }
            magicOk = (mn == 3 && mp[0] == 'O' && mp[1] == 'R' && mp[2] == 'C');
        } else {
            if (!psr.skipField(wt)) { rep.errCode = 105; return rep; }
        }
    }
    if (!magicOk || compKind != CompressionKind.LZ4) { rep.errCode = 4; return rep; }
    if (footerLen + psLen + 1 > len) { rep.errCode = 5; return rep; }

    // 2. Decompress & parse File Footer Protobuf (with memory64 StripeInformation directory)
    const(ubyte)* footerCompPtr = data + (len - 1 - psLen - footerLen);
    ByteBuf footerBuf;
    footerBuf.initCap(4096);
    if (!orcDecompressStreamLZ4(footerCompPtr, cast(size_t) footerLen, footerBuf)) {
        glorp_free(footerBuf.ptr);
        rep.errCode = 6;
        return rep;
    }

    StripeInfo[16] stripes;
    uint numStripes = 0;
    ColumnStats[NUM_COLS] footerStats;
    uint numFooterStats = 0;
    ulong footerRows = 0;

    PbReader fr;
    fr.init(footerBuf.ptr, footerBuf.len);
    while (!fr.eof()) {
        uint f;
        WireType wt;
        if (!fr.readTag(f, wt)) { rep.errCode = 110; return rep; }
        if (f == 3 && wt == WireType.LEN_DELIM) {
            const(ubyte)* sp;
            size_t sn;
            if (!fr.readBytes(sp, sn)) { rep.errCode = 111; return rep; }
            if (numStripes < 16) {
                StripeInfo si;
                memset(&si, 0, StripeInfo.sizeof);
                PbReader sr;
                sr.init(sp, sn);
                while (!sr.eof()) {
                    uint sf;
                    WireType swt;
                    if (!sr.readTag(sf, swt)) { rep.errCode = 112; return rep; }
                    ulong v;
                    if (swt == WireType.VARINT && sr.readVarint(v)) {
                        if (sf == 1) si.offset = v;
                        else if (sf == 2) si.indexLength = v;
                        else if (sf == 3) si.dataLength = v;
                        else if (sf == 4) si.footerLength = v;
                        else if (sf == 5) si.numberOfRows = v;
                    } else {
                        if (!sr.skipField(swt)) { rep.errCode = 113; return rep; }
                    }
                }
                stripes[numStripes++] = si;
            }
        } else if (f == 6 && wt == WireType.VARINT) {
            if (!fr.readVarint(footerRows)) { rep.errCode = 114; return rep; }
        } else if (f == 7 && wt == WireType.LEN_DELIM) {
            const(ubyte)* sp;
            size_t sn;
            if (!fr.readBytes(sp, sn)) { rep.errCode = 115; return rep; }
            if (numFooterStats < NUM_COLS) {
                if (!pbDecodeColumnStats(sp, sn, footerStats[numFooterStats])) { rep.errCode = 116; return rep; }
                numFooterStats++;
            }
        } else {
            if (!fr.skipField(wt)) { rep.errCode = 117; return rep; }
        }
    }
    glorp_free(footerBuf.ptr);

    if (numStripes != NUM_STRIPES || footerRows != expected.totalRows) { rep.errCode = 7; return rep; }

    // 3. Decode every stripe: verify StripeFooter, RowIndex, BloomFilters, and all 6 data columns!
    long* decEventId   = cast(long*)   glorp_malloc(ROWS_PER_STRIPE * long.sizeof);
    long* decTenantId  = cast(long*)   glorp_malloc(ROWS_PER_STRIPE * long.sizeof);
    long* decTimestamp = cast(long*)   glorp_malloc(ROWS_PER_STRIPE * long.sizeof);
    double* decAmount  = cast(double*) glorp_malloc(ROWS_PER_STRIPE * double.sizeof);
    ubyte* decAmtPres  = cast(ubyte*)  glorp_malloc(ROWS_PER_STRIPE);
    long* decCatIdx    = cast(long*)   glorp_malloc(ROWS_PER_STRIPE * long.sizeof);
    ubyte* decFlagged  = cast(ubyte*)  glorp_malloc(ROWS_PER_STRIPE);

    ColumnStats[NUM_COLS] recomputedStats;
    for (uint c = 0; c < NUM_COLS; c++) recomputedStats[c].clear();

    ByteBuf decBuf;
    decBuf.initCap(16384);
    ulong scanHash = 0xcbf29ce484222325UL;

    // Selective analytical query predicate for Bloom + RowIndex pushdown:
    //   tenant_id in [100, 140] AND category == "compute.wasm" AND event_id >= 20_000_000
    immutable string TARGET_CAT = "compute.wasm";
    enum long TARGET_EVENT_MIN = 20_000_000L;

    for (uint s = 0; s < numStripes; s++) {
        StripeInfo si = stripes[s];
        ulong stripeEnd = si.offset + si.indexLength + si.dataLength + si.footerLength;
        if (stripeEnd > len) return rep;

        // Decompress & parse StripeFooter
        const(ubyte)* sfPtr = data + si.offset + si.indexLength + si.dataLength;
        if (!orcDecompressStreamLZ4(sfPtr, cast(size_t) si.footerLength, decBuf)) { rep.errCode = 120; return rep; }

        StreamDesc[24] streams;
        uint numStreams = 0;
        ColumnEncDesc[NUM_COLS] colEncs;
        uint numColEncs = 0;

        PbReader sfr;
        sfr.init(decBuf.ptr, decBuf.len);
        while (!sfr.eof()) {
            uint f;
            WireType wt;
            if (!sfr.readTag(f, wt)) return rep;
            if (f == 1 && wt == WireType.LEN_DELIM) {
                const(ubyte)* sp;
                size_t sn;
                if (!sfr.readBytes(sp, sn)) return rep;
                StreamDesc sd = StreamDesc(0, 0, 0);
                PbReader sr;
                sr.init(sp, sn);
                while (!sr.eof()) {
                    uint sf;
                    WireType swt;
                    if (!sr.readTag(sf, swt)) return rep;
                    ulong v;
                    if (swt == WireType.VARINT && sr.readVarint(v)) {
                        if (sf == 1) sd.kind = cast(uint) v;
                        else if (sf == 2) sd.column = cast(uint) v;
                        else if (sf == 3) sd.length = v;
                    } else if (!sr.skipField(swt)) return rep;
                }
                if (numStreams < 24) streams[numStreams++] = sd;
            } else if (f == 2 && wt == WireType.LEN_DELIM) {
                const(ubyte)* sp;
                size_t sn;
                if (!sfr.readBytes(sp, sn)) return rep;
                ColumnEncDesc ce = ColumnEncDesc(0, 0);
                PbReader sr;
                sr.init(sp, sn);
                while (!sr.eof()) {
                    uint sf;
                    WireType swt;
                    if (!sr.readTag(sf, swt)) return rep;
                    ulong v;
                    if (swt == WireType.VARINT && sr.readVarint(v)) {
                        if (sf == 1) ce.kind = cast(uint) v;
                        else if (sf == 2) ce.dictionarySize = cast(uint) v;
                    } else if (!sr.skipField(swt)) return rep;
                }
                if (numColEncs < NUM_COLS) colEncs[numColEncs++] = ce;
            } else if (!sfr.skipField(wt)) return rep;
        }

        // Walk all streams in stripe order, decoding index streams & data streams
        ColumnStats[ROW_GROUPS_PER_STRIPE] rgEventStats;
        OrcBloomFilter[ROW_GROUPS_PER_STRIPE] rgCatBlooms;
        OrcBloomFilter[ROW_GROUPS_PER_STRIPE] rgEventBlooms;
        for (uint g = 0; g < ROW_GROUPS_PER_STRIPE; g++) {
            rgEventStats[g].clear();
            rgCatBlooms[g].initFilter();
            rgEventBlooms[g].initFilter();
        }

        ubyte[512] dictBytes;
        size_t dictBytesLen = 0;
        long[32] dictLens;
        uint dictSize = colEncs[5].dictionarySize;
        size_t[32] dictOffsets;

        ulong curOff = si.offset;
        uint nRows = cast(uint) si.numberOfRows;
        uint amtNonNullCount = 0;

        for (uint st = 0; st < numStreams; st++) {
            StreamDesc sd = streams[st];
            const(ubyte)* sPtr = data + curOff;
            curOff += sd.length;

            if (!orcDecompressStreamLZ4(sPtr, cast(size_t) sd.length, decBuf)) { rep.errCode = 130; return rep; }

            if (sd.kind == StreamKind.ROW_INDEX && sd.column == 1) {
                // Decode per-row-group event_id ColumnStatistics for min/max pushdown
                PbReader rir;
                rir.init(decBuf.ptr, decBuf.len);
                uint g = 0;
                while (!rir.eof() && g < ROW_GROUPS_PER_STRIPE) {
                    uint f;
                    WireType wt;
                    if (!rir.readTag(f, wt)) return rep;
                    if (f == 1 && wt == WireType.LEN_DELIM) {
                        const(ubyte)* ep;
                        size_t en;
                        if (!rir.readBytes(ep, en)) return rep;
                        PbReader er;
                        er.init(ep, en);
                        while (!er.eof()) {
                            uint ef;
                            WireType ewt;
                            if (!er.readTag(ef, ewt)) return rep;
                            if (ef == 2 && ewt == WireType.LEN_DELIM) {
                                const(ubyte)* stp;
                                size_t stn;
                                if (!er.readBytes(stp, stn)) return rep;
                                if (!pbDecodeColumnStats(stp, stn, rgEventStats[g])) return rep;
                            } else if (!er.skipField(ewt)) return rep;
                        }
                        g++;
                    } else if (!rir.skipField(wt)) return rep;
                }
            } else if (sd.kind == StreamKind.BLOOM_FILTER_UTF8 && (sd.column == 1 || sd.column == 5)) {
                PbReader bfr;
                bfr.init(decBuf.ptr, decBuf.len);
                uint g = 0;
                while (!bfr.eof() && g < ROW_GROUPS_PER_STRIPE) {
                    uint f;
                    WireType wt;
                    if (!bfr.readTag(f, wt)) return rep;
                    if (f == 1 && wt == WireType.LEN_DELIM) {
                        const(ubyte)* bp;
                        size_t bn;
                        if (!bfr.readBytes(bp, bn)) return rep;
                        if (sd.column == 1) {
                            if (!rgEventBlooms[g].decodeProto(bp, bn)) return rep;
                        } else {
                            if (!rgCatBlooms[g].decodeProto(bp, bn)) return rep;
                        }
                        g++;
                    } else if (!bfr.skipField(wt)) return rep;
                }
            } else if (sd.kind == StreamKind.DATA && sd.column == 1) {
                if (!rleV2Decode(decBuf.ptr, decBuf.len, true, decEventId, nRows)) { rep.errCode = 21; return rep; }
            } else if (sd.kind == StreamKind.DATA && sd.column == 2) {
                if (!rleV2Decode(decBuf.ptr, decBuf.len, true, decTenantId, nRows)) { rep.errCode = 22; return rep; }
            } else if (sd.kind == StreamKind.DATA && sd.column == 3) {
                if (!rleV2Decode(decBuf.ptr, decBuf.len, true, decTimestamp, nRows)) { rep.errCode = 23; return rep; }
            } else if (sd.kind == StreamKind.PRESENT && sd.column == 4) {
                enum size_t BITMAP_BYTES = (ROWS_PER_STRIPE + 7) / 8;
                ubyte[BITMAP_BYTES] bits;
                if (!byteRleDecode(decBuf.ptr, decBuf.len, bits.ptr, BITMAP_BYTES)) { rep.errCode = 24; return rep; }
                amtNonNullCount = 0;
                for (uint r = 0; r < nRows; r++) {
                    ubyte p = (bits[r >> 3] & cast(ubyte)(0x80u >> (r & 7))) != 0 ? 1 : 0;
                    decAmtPres[r] = p;
                    if (p != 0) amtNonNullCount++;
                }
            } else if (sd.kind == StreamKind.DATA && sd.column == 4) {
                if (decBuf.len != cast(size_t) amtNonNullCount * 8) { rep.errCode = 140; return rep; }
                size_t p = 0;
                for (uint r = 0; r < nRows; r++) {
                    if (decAmtPres[r] != 0) {
                        ulong b = cast(ulong) decBuf.ptr[p + 0]
                            | (cast(ulong) decBuf.ptr[p + 1] << 8)
                            | (cast(ulong) decBuf.ptr[p + 2] << 16)
                            | (cast(ulong) decBuf.ptr[p + 3] << 24)
                            | (cast(ulong) decBuf.ptr[p + 4] << 32)
                            | (cast(ulong) decBuf.ptr[p + 5] << 40)
                            | (cast(ulong) decBuf.ptr[p + 6] << 48)
                            | (cast(ulong) decBuf.ptr[p + 7] << 56);
                        decAmount[r] = *cast(double*)&b;
                        p += 8;
                    } else {
                        decAmount[r] = 0.0;
                    }
                }
            } else if (sd.kind == StreamKind.DICTIONARY_DATA && sd.column == 5) {
                if (decBuf.len > 512) return rep;
                memcpy(dictBytes.ptr, decBuf.ptr, decBuf.len);
                dictBytesLen = decBuf.len;
            } else if (sd.kind == StreamKind.LENGTH && sd.column == 5) {
                if (dictSize > 32) { rep.errCode = 150; return rep; }
                if (!rleV2Decode(decBuf.ptr, decBuf.len, false, dictLens.ptr, dictSize)) { rep.errCode = 151; return rep; }
                size_t off = 0;
                for (uint d = 0; d < dictSize; d++) {
                    dictOffsets[d] = off;
                    off += cast(size_t) dictLens[d];
                }
                if (off != dictBytesLen) { rep.errCode = 152; return rep; }
            } else if (sd.kind == StreamKind.DATA && sd.column == 5) {
                if (!rleV2Decode(decBuf.ptr, decBuf.len, false, decCatIdx, nRows)) { rep.errCode = 153; return rep; }
            } else if (sd.kind == StreamKind.DATA && sd.column == 6) {
                enum size_t BITMAP_BYTES = (ROWS_PER_STRIPE + 7) / 8;
                ubyte[BITMAP_BYTES] bits;
                if (!byteRleDecode(decBuf.ptr, decBuf.len, bits.ptr, BITMAP_BYTES)) { rep.errCode = 154; return rep; }
                for (uint r = 0; r < nRows; r++) {
                    decFlagged[r] = (bits[r >> 3] & cast(ubyte)(0x80u >> (r & 7))) != 0 ? 1 : 0;
                }
            }
        }

        // Verify decoded rows against statistics & run row-group predicate pushdown!
        for (uint g = 0; g < ROW_GROUPS_PER_STRIPE; g++) {
            uint rStart = g * ROW_INDEX_STRIDE;
            uint rEnd = rStart + ROW_INDEX_STRIDE;

            // Predicate pushdown check using RowIndex min/max + BloomFilter
            bool passMinMax = rgEventStats[g].intMax >= TARGET_EVENT_MIN;
            bool passBloom = rgCatBlooms[g].testString(cast(const(ubyte)*) TARGET_CAT.ptr, TARGET_CAT.length);
            // Also probe event_id Bloom filter with a known first row of the group to verify zero false negatives
            if (!rgEventBlooms[g].testLong(decEventId[rStart])) { rep.errCode = 31; return rep; }

            if (!passMinMax || !passBloom) {
                rep.prunedRowGroups++;
            } else {
                rep.scannedRowGroups++;
                for (uint r = rStart; r < rEnd; r++) {
                    uint ci = cast(uint) decCatIdx[r];
                    size_t clen = cast(size_t) dictLens[ci];
                    const(ubyte)* cptr = dictBytes.ptr + dictOffsets[ci];
                    if (decEventId[r] >= TARGET_EVENT_MIN &&
                        decTenantId[r] >= 100 && decTenantId[r] <= 140 &&
                        clen == TARGET_CAT.length &&
                        cmpBytes(cptr, clen, cast(const(ubyte)*) TARGET_CAT.ptr, TARGET_CAT.length) == 0)
                    {
                        rep.queryMatchedRows++;
                        if (decAmtPres[r] != 0) {
                            long cents = cast(long)(decAmount[r] * 100.0);
                            rep.querySumCents += cast(ulong) cents;
                        }
                    }
                }
            }

            // Full-scan row verification & stats recomputation
            for (uint r = rStart; r < rEnd; r++) {
                recomputedStats[0].numberOfValues++;
                recomputedStats[1].addInt(decEventId[r]);
                recomputedStats[2].addInt(decTenantId[r]);
                recomputedStats[3].addInt(decTimestamp[r]);
                if (decAmtPres[r] != 0) recomputedStats[4].addDouble(decAmount[r]);
                else recomputedStats[4].addNull();

                uint ci = cast(uint) decCatIdx[r];
                const(ubyte)* cptr = dictBytes.ptr + dictOffsets[ci];
                size_t clen = cast(size_t) dictLens[ci];
                recomputedStats[5].addString(cptr, clen);
                recomputedStats[6].addBool(decFlagged[r] != 0);

                scanHash = fnvMix(scanHash, cast(ulong) decEventId[r]);
                scanHash = fnvMix(scanHash, cast(ulong) decTenantId[r]);
                scanHash = fnvMix(scanHash, cast(ulong) decTimestamp[r]);
                scanHash = fnvMix(scanHash, *cast(ulong*)&decAmount[r]);
                scanHash = fnvMix(scanHash, cast(ulong) ci ^ (cast(ulong) decFlagged[r] << 8));
            }
        }

        rep.stripesDecoded++;
        rep.totalRowsDecoded += nRows;
    }

    // Strict column-statistics equality check between Footer metadata and recomputed decoded values!
    for (uint c = 1; c < NUM_COLS; c++) {
        if (recomputedStats[c].numberOfValues != footerStats[c].numberOfValues) { rep.errCode = 40 + c; return rep; }
        if (recomputedStats[c].hasInt) {
            if (recomputedStats[c].intMin != footerStats[c].intMin ||
                recomputedStats[c].intMax != footerStats[c].intMax ||
                recomputedStats[c].intSum != footerStats[c].intSum) { rep.errCode = 50 + c; return rep; }
        }
        if (recomputedStats[c].hasString) {
            if (recomputedStats[c].strTotalLen != footerStats[c].strTotalLen) { rep.errCode = 60 + c; return rep; }
        }
        if (recomputedStats[c].hasBucket) {
            if (recomputedStats[c].trueCount != footerStats[c].trueCount) { rep.errCode = 70 + c; return rep; }
        }
    }

    glorp_free(decEventId);
    glorp_free(decTenantId);
    glorp_free(decTimestamp);
    glorp_free(decAmount);
    glorp_free(decAmtPres);
    glorp_free(decCatIdx);
    glorp_free(decFlagged);
    glorp_free(decBuf.ptr);

    rep.fullScanHash = scanHash;
    rep.ok = true;
    return rep;
}
