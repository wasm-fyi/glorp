module stripe;

import orc_types;
import protobuf;
import rlev2;
import bloom;
import orc_chunk;

enum uint NUM_STRIPES = 4;
enum uint ROWS_PER_STRIPE = 1536;
enum uint ROW_INDEX_STRIDE = 256;
enum uint ROW_GROUPS_PER_STRIPE = ROWS_PER_STRIPE / ROW_INDEX_STRIDE; // 6
enum uint TOTAL_ROWS = NUM_STRIPES * ROWS_PER_STRIPE; // 6,144
enum uint NUM_COLS = 7; // 0=root struct, 1..6=leaf columns

immutable string[16] CATEGORY_VOCAB = [
    "payments.card",
    "payments.ach",
    "payments.wire",
    "payments.crypto",
    "compute.gpu",
    "compute.wasm",
    "storage.s3",
    "storage.nvme",
    "network.egress",
    "network.cdn",
    "ml.inference",
    "ml.training",
    "auth.oauth",
    "auth.webauthn",
    "telemetry.span",
    "telemetry.metric",
];

struct OrcWriteSummary {
    ulong fileSize;
    ulong totalRows;
    RleV2ModeCounts rleCounts;
    ColumnStats[NUM_COLS] fileStats;
}

@nogc nothrow private ulong splitmix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

@nogc nothrow void writeOrcFile(ref ByteBuf fileOut, ref OrcWriteSummary summary) {
    fileOut.initCap(256 * 1024);
    summary.totalRows = TOTAL_ROWS;
    summary.rleCounts = RleV2ModeCounts(0, 0, 0, 0);
    for (uint c = 0; c < NUM_COLS; c++) {
        summary.fileStats[c].clear();
    }

    // 1. Official Apache ORC 3-byte magic header "ORC"
    immutable ubyte[3] ORC_MAGIC = ['O', 'R', 'C'];
    fileOut.putBytes(ORC_MAGIC.ptr, 3);

    StripeInfo[NUM_STRIPES] stripeInfos;
    ulong rng = 0x243F6A8885A308D3UL;

    // Reusable column arrays per stripe
    long* colEventId   = cast(long*)   glorp_malloc(ROWS_PER_STRIPE * long.sizeof);
    long* colTenantId  = cast(long*)   glorp_malloc(ROWS_PER_STRIPE * long.sizeof);
    long* colTimestamp = cast(long*)   glorp_malloc(ROWS_PER_STRIPE * long.sizeof);
    double* colAmount  = cast(double*) glorp_malloc(ROWS_PER_STRIPE * double.sizeof);
    ubyte* colAmtPres  = cast(ubyte*)  glorp_malloc(ROWS_PER_STRIPE);
    uint* colCatIdx    = cast(uint*)   glorp_malloc(ROWS_PER_STRIPE * uint.sizeof);
    ubyte* colFlagged  = cast(ubyte*)  glorp_malloc(ROWS_PER_STRIPE);

    long baseTs = 1735689600000L; // 2025-01-01T00:00:00Z

    for (uint s = 0; s < NUM_STRIPES; s++) {
        // Synthesize realistic analytical stripe rows exercising all 4 RLEv2 modes:
        // - event_id: blocks of monotonic DELTA + periodic large outlier spikes (PATCHED_BASE)
        // - tenant_id: sticky bursts (SHORT_REPEAT) + varied tenant IDs (DIRECT)
        // - timestamp_ms: strictly non-decreasing variable-step DELTA
        // - amount: doubles with ~12% NULLs (PRESENT Byte-RLE bitmap)
        // - category: 16-entry dictionary strings (DICTIONARY_V2)
        // - is_flagged: boolean bit-packed Byte-RLE
        long curEventBase = cast(long)(s + 1) * 10_000_000L;
        for (uint r = 0; r < ROWS_PER_STRIPE; r++) {
            ulong h = splitmix64(rng);

            // event_id: alternate between monotonic blocks and outlier-spiked blocks
            if (((r >> 6) & 1) == 0) {
                colEventId[r] = curEventBase + cast(long) r * 17L + cast(long)(h & 7);
            } else {
                // Mostly small offsets around curEventBase, with 1-in-32 large outlier to trigger PATCHED_BASE
                if ((r & 31) == 15) {
                    colEventId[r] = curEventBase + 2_500_000L + cast(long)(h & 0xFFFF);
                } else {
                    colEventId[r] = curEventBase + cast(long)(h & 0x3F);
                }
            }

            // tenant_id: runs of 5..8 identical tenants (SHORT_REPEAT) interspersed with hashed tenants (DIRECT)
            if (((r >> 5) & 1) == 0) {
                colTenantId[r] = cast(long)(100 + ((r / 6) % 23));
            } else {
                colTenantId[r] = cast(long)((h % 4096) - 500);
            }

            // timestamp_ms: monotonic DELTA
            baseTs += 15 + cast(long)(h & 0x7F);
            colTimestamp[r] = baseTs;

            // amount: 1-in-8 NULLs
            if ((h & 7) == 0) {
                colAmtPres[r] = 0;
                colAmount[r] = 0.0;
            } else {
                colAmtPres[r] = 1;
                long cents = cast(long)((h >> 8) % 250000) - 2500;
                colAmount[r] = cast(double) cents * 0.01;
            }

            // category: skewed zipf-like distribution across 16 dictionary entries
            uint catPick = cast(uint)((h >> 24) & 0xFF);
            if (catPick < 96) colCatIdx[r] = (s * 2 + (catPick & 3)) & 15;
            else colCatIdx[r] = catPick & 15;

            // is_flagged
            colFlagged[r] = ((h >> 40) & 15) == 0 ? 1 : 0;
        }

        // Compute per-row-group statistics & Bloom filters + update file-level statistics
        ColumnStats[ROW_GROUPS_PER_STRIPE][NUM_COLS] rgStats;
        OrcBloomFilter[ROW_GROUPS_PER_STRIPE] bfEvent;
        OrcBloomFilter[ROW_GROUPS_PER_STRIPE] bfCat;

        for (uint g = 0; g < ROW_GROUPS_PER_STRIPE; g++) {
            for (uint c = 0; c < NUM_COLS; c++) rgStats[c][g].clear();
            bfEvent[g].initFilter();
            bfCat[g].initFilter();

            uint rStart = g * ROW_INDEX_STRIDE;
            uint rEnd = rStart + ROW_INDEX_STRIDE;
            for (uint r = rStart; r < rEnd; r++) {
                rgStats[0][g].numberOfValues++;
                rgStats[1][g].addInt(colEventId[r]);
                bfEvent[g].addLong(colEventId[r]);

                rgStats[2][g].addInt(colTenantId[r]);
                rgStats[3][g].addInt(colTimestamp[r]);

                if (colAmtPres[r] != 0) {
                    rgStats[4][g].addDouble(colAmount[r]);
                } else {
                    rgStats[4][g].addNull();
                }

                string cat = CATEGORY_VOCAB[colCatIdx[r]];
                rgStats[5][g].addString(cast(const(ubyte)*) cat.ptr, cat.length);
                bfCat[g].addString(cast(const(ubyte)*) cat.ptr, cat.length);

                rgStats[6][g].addBool(colFlagged[r] != 0);
            }
            for (uint c = 0; c < NUM_COLS; c++) {
                summary.fileStats[c].merge(rgStats[c][g]);
            }
        }

        // Record stripe start offset in memory64 file buffer
        ulong stripeStart = fileOut.len;
        StreamDesc[24] streams;
        uint numStreams = 0;

        ByteBuf rawStream;
        rawStream.initCap(16384);
        ByteBuf compStream;
        compStream.initCap(16384);

        // --- PHASE A: INDEX STREAMS (ROW_INDEX + BLOOM_FILTER_UTF8) ---
        ulong indexStart = fileOut.len;

        // Emit ROW_INDEX for columns 1..6
        for (uint c = 1; c < NUM_COLS; c++) {
            rawStream.reset();
            for (uint g = 0; g < ROW_GROUPS_PER_STRIPE; g++) {
                ByteBuf entry;
                entry.initCap(96);
                ulong[2] posArr = [cast(ulong)(g * ROW_INDEX_STRIDE), cast(ulong) g];
                pbWritePackedU64(entry, 1, posArr.ptr, 2);
                ByteBuf stBuf;
                stBuf.initCap(64);
                pbEncodeColumnStats(stBuf, rgStats[c][g]);
                pbWriteBytes(entry, 2, stBuf.ptr, stBuf.len);
                glorp_free(stBuf.ptr);
                pbWriteBytes(rawStream, 1, entry.ptr, entry.len);
                glorp_free(entry.ptr);
            }
            compStream.reset();
            orcCompressStreamLZ4(rawStream.ptr, rawStream.len, compStream);
            fileOut.putBytes(compStream.ptr, compStream.len);
            streams[numStreams++] = StreamDesc(StreamKind.ROW_INDEX, c, compStream.len);
        }

        // Emit BLOOM_FILTER_UTF8 for col 1 (event_id) and col 5 (category)
        {
            rawStream.reset();
            for (uint g = 0; g < ROW_GROUPS_PER_STRIPE; g++) {
                ByteBuf bfBuf;
                bfBuf.initCap(300);
                bfEvent[g].encodeProto(bfBuf);
                pbWriteBytes(rawStream, 1, bfBuf.ptr, bfBuf.len);
                glorp_free(bfBuf.ptr);
            }
            compStream.reset();
            orcCompressStreamLZ4(rawStream.ptr, rawStream.len, compStream);
            fileOut.putBytes(compStream.ptr, compStream.len);
            streams[numStreams++] = StreamDesc(StreamKind.BLOOM_FILTER_UTF8, 1, compStream.len);
        }
        {
            rawStream.reset();
            for (uint g = 0; g < ROW_GROUPS_PER_STRIPE; g++) {
                ByteBuf bfBuf;
                bfBuf.initCap(300);
                bfCat[g].encodeProto(bfBuf);
                pbWriteBytes(rawStream, 1, bfBuf.ptr, bfBuf.len);
                glorp_free(bfBuf.ptr);
            }
            compStream.reset();
            orcCompressStreamLZ4(rawStream.ptr, rawStream.len, compStream);
            fileOut.putBytes(compStream.ptr, compStream.len);
            streams[numStreams++] = StreamDesc(StreamKind.BLOOM_FILTER_UTF8, 5, compStream.len);
        }
        ulong indexLength = fileOut.len - indexStart;

        // --- PHASE B: DATA STREAMS (RLEv2 + Byte-RLE + Double + DICTIONARY_V2) ---
        ulong dataStart = fileOut.len;

        // Col 1: event_id (DATA, signed RLEv2)
        rawStream.reset();
        rleV2Encode(colEventId, ROWS_PER_STRIPE, true, rawStream, summary.rleCounts);
        compStream.reset();
        orcCompressStreamLZ4(rawStream.ptr, rawStream.len, compStream);
        fileOut.putBytes(compStream.ptr, compStream.len);
        streams[numStreams++] = StreamDesc(StreamKind.DATA, 1, compStream.len);

        // Col 2: tenant_id (DATA, signed RLEv2)
        rawStream.reset();
        rleV2Encode(colTenantId, ROWS_PER_STRIPE, true, rawStream, summary.rleCounts);
        compStream.reset();
        orcCompressStreamLZ4(rawStream.ptr, rawStream.len, compStream);
        fileOut.putBytes(compStream.ptr, compStream.len);
        streams[numStreams++] = StreamDesc(StreamKind.DATA, 2, compStream.len);

        // Col 3: timestamp_ms (DATA, signed RLEv2)
        rawStream.reset();
        rleV2Encode(colTimestamp, ROWS_PER_STRIPE, true, rawStream, summary.rleCounts);
        compStream.reset();
        orcCompressStreamLZ4(rawStream.ptr, rawStream.len, compStream);
        fileOut.putBytes(compStream.ptr, compStream.len);
        streams[numStreams++] = StreamDesc(StreamKind.DATA, 3, compStream.len);

        // Col 4: amount (PRESENT bit-packed Byte-RLE + DATA IEEE-754 LE doubles for non-nulls)
        {
            enum size_t BITMAP_BYTES = (ROWS_PER_STRIPE + 7) / 8;
            ubyte[BITMAP_BYTES] presBits;
            memset(presBits.ptr, 0, BITMAP_BYTES);
            for (uint r = 0; r < ROWS_PER_STRIPE; r++) {
                if (colAmtPres[r] != 0) {
                    presBits[r >> 3] |= cast(ubyte)(0x80u >> (r & 7));
                }
            }
            rawStream.reset();
            byteRleEncode(presBits.ptr, BITMAP_BYTES, rawStream);
            compStream.reset();
            orcCompressStreamLZ4(rawStream.ptr, rawStream.len, compStream);
            fileOut.putBytes(compStream.ptr, compStream.len);
            streams[numStreams++] = StreamDesc(StreamKind.PRESENT, 4, compStream.len);

            rawStream.reset();
            for (uint r = 0; r < ROWS_PER_STRIPE; r++) {
                if (colAmtPres[r] != 0) {
                    rawStream.putDoubleLE(colAmount[r]);
                }
            }
            compStream.reset();
            orcCompressStreamLZ4(rawStream.ptr, rawStream.len, compStream);
            fileOut.putBytes(compStream.ptr, compStream.len);
            streams[numStreams++] = StreamDesc(StreamKind.DATA, 4, compStream.len);
        }

        // Col 5: category (DICTIONARY_V2: DICTIONARY_DATA + LENGTH unsigned RLEv2 + DATA unsigned RLEv2)
        {
            // DICTIONARY_DATA
            rawStream.reset();
            long[16] dictLens;
            for (uint d = 0; d < 16; d++) {
                string sVal = CATEGORY_VOCAB[d];
                rawStream.putBytes(cast(const(ubyte)*) sVal.ptr, sVal.length);
                dictLens[d] = cast(long) sVal.length;
            }
            compStream.reset();
            orcCompressStreamLZ4(rawStream.ptr, rawStream.len, compStream);
            fileOut.putBytes(compStream.ptr, compStream.len);
            streams[numStreams++] = StreamDesc(StreamKind.DICTIONARY_DATA, 5, compStream.len);

            // LENGTH (unsigned RLEv2)
            rawStream.reset();
            rleV2Encode(dictLens.ptr, 16, false, rawStream, summary.rleCounts);
            compStream.reset();
            orcCompressStreamLZ4(rawStream.ptr, rawStream.len, compStream);
            fileOut.putBytes(compStream.ptr, compStream.len);
            streams[numStreams++] = StreamDesc(StreamKind.LENGTH, 5, compStream.len);

            // DATA (dictionary indices, unsigned RLEv2)
            long* catLongs = cast(long*) glorp_malloc(ROWS_PER_STRIPE * long.sizeof);
            for (uint r = 0; r < ROWS_PER_STRIPE; r++) catLongs[r] = colCatIdx[r];
            rawStream.reset();
            rleV2Encode(catLongs, ROWS_PER_STRIPE, false, rawStream, summary.rleCounts);
            glorp_free(catLongs);
            compStream.reset();
            orcCompressStreamLZ4(rawStream.ptr, rawStream.len, compStream);
            fileOut.putBytes(compStream.ptr, compStream.len);
            streams[numStreams++] = StreamDesc(StreamKind.DATA, 5, compStream.len);
        }

        // Col 6: is_flagged (BOOLEAN bit-packed Byte-RLE)
        {
            enum size_t BITMAP_BYTES = (ROWS_PER_STRIPE + 7) / 8;
            ubyte[BITMAP_BYTES] boolBits;
            memset(boolBits.ptr, 0, BITMAP_BYTES);
            for (uint r = 0; r < ROWS_PER_STRIPE; r++) {
                if (colFlagged[r] != 0) {
                    boolBits[r >> 3] |= cast(ubyte)(0x80u >> (r & 7));
                }
            }
            rawStream.reset();
            byteRleEncode(boolBits.ptr, BITMAP_BYTES, rawStream);
            compStream.reset();
            orcCompressStreamLZ4(rawStream.ptr, rawStream.len, compStream);
            fileOut.putBytes(compStream.ptr, compStream.len);
            streams[numStreams++] = StreamDesc(StreamKind.DATA, 6, compStream.len);
        }

        ulong dataLength = fileOut.len - dataStart;

        // --- PHASE C: STRIPE FOOTER (Protobuf compressed via LZ4 chunk) ---
        ulong footerStart = fileOut.len;
        rawStream.reset();
        for (uint st = 0; st < numStreams; st++) {
            ByteBuf sb;
            sb.initCap(32);
            pbWriteUint64(sb, 1, streams[st].kind);
            pbWriteUint64(sb, 2, streams[st].column);
            pbWriteUint64(sb, 3, streams[st].length);
            pbWriteBytes(rawStream, 1, sb.ptr, sb.len);
            glorp_free(sb.ptr);
        }
        ColumnEncDesc[NUM_COLS] colEncs = [
            ColumnEncDesc(ColumnEncodingKind.DIRECT, 0),
            ColumnEncDesc(ColumnEncodingKind.DIRECT_V2, 0),
            ColumnEncDesc(ColumnEncodingKind.DIRECT_V2, 0),
            ColumnEncDesc(ColumnEncodingKind.DIRECT_V2, 0),
            ColumnEncDesc(ColumnEncodingKind.DIRECT, 0),
            ColumnEncDesc(ColumnEncodingKind.DICTIONARY_V2, 16),
            ColumnEncDesc(ColumnEncodingKind.DIRECT, 0),
        ];
        for (uint c = 0; c < NUM_COLS; c++) {
            ByteBuf cb;
            cb.initCap(16);
            pbWriteUint64(cb, 1, colEncs[c].kind);
            if (colEncs[c].dictionarySize > 0) {
                pbWriteUint64(cb, 2, colEncs[c].dictionarySize);
            }
            pbWriteBytes(rawStream, 2, cb.ptr, cb.len);
            glorp_free(cb.ptr);
        }
        compStream.reset();
        orcCompressStreamLZ4(rawStream.ptr, rawStream.len, compStream);
        fileOut.putBytes(compStream.ptr, compStream.len);
        ulong footerLength = fileOut.len - footerStart;

        stripeInfos[s] = StripeInfo(stripeStart, indexLength, dataLength, footerLength, ROWS_PER_STRIPE);

        glorp_free(rawStream.ptr);
        glorp_free(compStream.ptr);
    }

    ulong contentLength = fileOut.len;

    // 2. Serialize File Footer Protobuf (compressed with ORC LZ4 chunk)
    ByteBuf footerRaw;
    footerRaw.initCap(4096);
    pbWriteUint64(footerRaw, 1, 3); // headerLength = 3 ("ORC")
    pbWriteUint64(footerRaw, 2, contentLength);
    // field 3: repeated StripeInformation stripes (memory64 offsets!)
    for (uint s = 0; s < NUM_STRIPES; s++) {
        ByteBuf si;
        si.initCap(48);
        pbWriteUint64(si, 1, stripeInfos[s].offset);
        pbWriteUint64(si, 2, stripeInfos[s].indexLength);
        pbWriteUint64(si, 3, stripeInfos[s].dataLength);
        pbWriteUint64(si, 4, stripeInfos[s].footerLength);
        pbWriteUint64(si, 5, stripeInfos[s].numberOfRows);
        pbWriteBytes(footerRaw, 3, si.ptr, si.len);
        glorp_free(si.ptr);
    }
    // field 4: repeated Type types (schema tree)
    {
        // Type 0: STRUCT with subtypes [1,2,3,4,5,6]
        ByteBuf t0;
        t0.initCap(128);
        pbWriteUint64(t0, 1, TypeKind.STRUCT);
        ulong[6] subs = [1, 2, 3, 4, 5, 6];
        pbWritePackedU64(t0, 2, subs.ptr, 6);
        immutable string[6] fieldNames = ["event_id", "tenant_id", "timestamp_ms", "amount", "category", "is_flagged"];
        for (uint k = 0; k < 6; k++) {
            pbWriteBytes(t0, 3, cast(const(ubyte)*) fieldNames[k].ptr, fieldNames[k].length);
        }
        pbWriteBytes(footerRaw, 4, t0.ptr, t0.len);
        glorp_free(t0.ptr);

        immutable uint[6] leafKinds = [
            TypeKind.LONG, TypeKind.INT, TypeKind.LONG,
            TypeKind.DOUBLE, TypeKind.STRING, TypeKind.BOOLEAN
        ];
        for (uint k = 0; k < 6; k++) {
            ByteBuf tk;
            tk.initCap(16);
            pbWriteUint64(tk, 1, leafKinds[k]);
            pbWriteBytes(footerRaw, 4, tk.ptr, tk.len);
            glorp_free(tk.ptr);
        }
    }
    pbWriteUint64(footerRaw, 6, TOTAL_ROWS);
    // field 7: repeated ColumnStatistics statistics
    for (uint c = 0; c < NUM_COLS; c++) {
        ByteBuf stBuf;
        stBuf.initCap(64);
        pbEncodeColumnStats(stBuf, summary.fileStats[c]);
        pbWriteBytes(footerRaw, 7, stBuf.ptr, stBuf.len);
        glorp_free(stBuf.ptr);
    }
    pbWriteUint64(footerRaw, 8, ROW_INDEX_STRIDE);

    ByteBuf footerComp;
    footerComp.initCap(4096);
    orcCompressStreamLZ4(footerRaw.ptr, footerRaw.len, footerComp);
    fileOut.putBytes(footerComp.ptr, footerComp.len);
    ulong footerBytesLen = footerComp.len;

    // 3. Serialize uncompressed PostScript Protobuf
    ByteBuf ps;
    ps.initCap(64);
    pbWriteUint64(ps, 1, footerBytesLen);
    pbWriteUint64(ps, 2, CompressionKind.LZ4);
    pbWriteUint64(ps, 3, ORC_CHUNK_SIZE);
    ulong[2] ver = [0, 12]; // ORC v0.12
    pbWritePackedU64(ps, 4, ver.ptr, 2);
    pbWriteBytes(ps, 8000, ORC_MAGIC.ptr, 3);
    fileOut.putBytes(ps.ptr, ps.len);

    // 4. Final 1-byte postscript length
    fileOut.putByte(cast(ubyte) ps.len);

    summary.fileSize = fileOut.len;

    glorp_free(colEventId);
    glorp_free(colTenantId);
    glorp_free(colTimestamp);
    glorp_free(colAmount);
    glorp_free(colAmtPres);
    glorp_free(colCatIdx);
    glorp_free(colFlagged);
    glorp_free(footerRaw.ptr);
    glorp_free(footerComp.ptr);
    glorp_free(ps.ptr);
}
