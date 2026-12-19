module main;

import pg_wire;
import pg_messages;

extern(C) @nogc nothrow:

private ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

private ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15UL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private int runKAT(ubyte* scratch) {
    PgWriter w;
    w.init(scratch, 2048);

    // 1. Startup + Parse + Bind with NULL parameter
    writeStartupMessage(&w, "glorp_svc", 9, "telemetry_db", 12);
    uint[2] pOids = [OID_TEXT, OID_INT8];
    writeParseMessage(&w, "q_events", 8,
        "SELECT id, tenant, amount, latency_ms, payload, created_at FROM ledger_events WHERE tenant = $1 AND id >= $2",
        104, pOids.ptr, 2);

    PgParamVal[2] bParams;
    bParams[0] = PgParamVal(true, null, 0); // NULL param (-1)
    ubyte[8] idBe;
    writeU64BE(idBe.ptr, 42UL);
    bParams[1] = PgParamVal(false, idBe.ptr, 8);
    ushort[2] pFmts = [0, 1];
    ushort[1] rFmts = [1];
    writeBindMessage(&w, "", 0, "q_events", 8, pFmts.ptr, 2, bParams.ptr, 2, rFmts.ptr, 1);
    writeExecuteMessage(&w, "", 0, 256);
    writeSyncMessage(&w);
    if (w.err) return -1;

    PgFrameView fv;
    if (!readPgFrame(scratch, w.pos, 0, true, &fv) || !fv.valid) return -2;
    if (readU32BE(fv.payload) != PG_PROTOCOL_3_0) return -3;
    size_t off = fv.nextOffset;

    if (!readPgFrame(scratch, w.pos, off, false, &fv) || fv.tag != 'P') return -4;
    int slen = simdFindNul(fv.payload, fv.payloadLen);
    if (slen != 8) return -5;
    off = fv.nextOffset;

    if (!readPgFrame(scratch, w.pos, off, false, &fv) || fv.tag != 'B') return -6;
    off = fv.nextOffset;
    if (!readPgFrame(scratch, w.pos, off, false, &fv) || fv.tag != 'E') return -7;
    off = fv.nextOffset;
    if (!readPgFrame(scratch, w.pos, off, false, &fv) || fv.tag != 'S') return -8;

    // 2. Corrupted DataRow (-2 column length) must fail parseDataRow
    ubyte[10] badRow;
    writeU16BE(badRow.ptr, 1);
    writeI32BE(badRow.ptr + 2, -2);
    PgRowSummary rowSum;
    if (parseDataRow(badRow.ptr, 6, &rowSum)) return -9;

    return 0;
}

ulong benchmark() {
    glorp_heap_reset();

    enum size_t STREAM_CAP = 131072;
    ubyte* feBuf = cast(ubyte*)glorp_malloc(8192);
    ubyte* beBuf = cast(ubyte*)glorp_malloc(STREAM_CAP);
    if (feBuf is null || beBuf is null) return 0xDEAD0001UL;

    if (runKAT(feBuf) != 0) return 0xDEAD0002UL;

    // Frontend query pipeline
    PgWriter fe;
    fe.init(feBuf, 8192);
    writeStartupMessage(&fe, "analytics", 9, "prod_warehouse", 14);
    uint[3] qOids = [OID_TEXT, OID_INT8, OID_INT4];
    const(char)* sql =
        "SELECT event_id, tenant_slug, amount_cents, latency_us, trace_blob, ts_epoch FROM events_v3 WHERE tenant_slug = $1 AND event_id >= $2 AND shard = $3";
    writeParseMessage(&fe, "stmt_ledger_v3", 14, sql, 152, qOids.ptr, 3);

    ubyte[8] minIdBe;
    writeU64BE(minIdBe.ptr, 100000UL);
    ubyte[4] shardBe;
    writeI32BE(shardBe.ptr, 7);
    PgParamVal[3] bindParams;
    bindParams[0] = PgParamVal(false, cast(const(ubyte)*)"acme-corp".ptr, 9);
    bindParams[1] = PgParamVal(false, minIdBe.ptr, 8);
    bindParams[2] = PgParamVal(true, null, 0); // NULL shard -> all shards
    ushort[3] paramFmts = [0, 1, 1];
    ushort[6] resFmts = [1, 0, 1, 1, 1, 1];
    writeBindMessage(&fe, "p0", 2, "stmt_ledger_v3", 14, paramFmts.ptr, 3, bindParams.ptr, 3, resFmts.ptr, 6);
    writeExecuteMessage(&fe, "p0", 2, 0);
    writeSyncMessage(&fe);
    if (fe.err) return 0xDEAD0003UL;

    // Backend response stream: RowDescription + 256 DataRows + CommandComplete + ReadyForQuery
    PgWriter be;
    be.init(beBuf, STREAM_CAP);

    // ParseComplete ('1') + BindComplete ('2')
    be.beginMessage('1'); be.endFrame();
    be.beginMessage('2'); be.endFrame();

    PgColDesc[6] cols;
    cols[0] = PgColDesc("event_id",     8, 41001, 1, OID_INT8,        8, -1, 1);
    cols[1] = PgColDesc("tenant_slug", 11, 41001, 2, OID_TEXT,       -1, -1, 0);
    cols[2] = PgColDesc("amount_cents",12, 41001, 3, OID_INT8,        8, -1, 1);
    cols[3] = PgColDesc("latency_us",  10, 41001, 4, OID_INT4,        4, -1, 1);
    cols[4] = PgColDesc("trace_blob",  10, 41001, 5, OID_BYTEA,      -1, -1, 1);
    cols[5] = PgColDesc("ts_epoch",     8, 41001, 6, OID_TIMESTAMPTZ, 8, -1, 1);
    writeRowDescription(&be, cols.ptr, 6);

    ulong rng = 0x123456789ABCDEF0UL;
    ulong expectedNullXor = 0;
    enum uint ROW_COUNT = 256;

    ubyte[8] col0Buf;
    ubyte[24] col1Buf;
    ubyte[8] col2Buf;
    ubyte[4] col3Buf;
    ubyte[48] col4Buf;
    ubyte[8] col5Buf;

    for (uint r = 0; r < ROW_COUNT; r++) {
        ulong r0 = splitmix64(&rng);
        ulong r1 = splitmix64(&rng);

        PgParamVal[6] vals;
        writeU64BE(col0Buf.ptr, 100000UL + r * 3UL);
        vals[0] = PgParamVal(false, col0Buf.ptr, 8);

        // Column 1: tenant_slug text (non-null)
        size_t slugLen = 10 + (r & 7);
        for (size_t k = 0; k < slugLen; k++) {
            col1Buf[k] = cast(ubyte)('a' + ((r + k) % 26));
        }
        vals[1] = PgParamVal(false, col1Buf.ptr, slugLen);

        // Column 2: amount_cents (nullable when r % 7 == 0)
        if (r % 7 == 0) {
            vals[2] = PgParamVal(true, null, 0);
        } else {
            writeU64BE(col2Buf.ptr, (r0 & 0xFFFFFUL) + 100UL);
            vals[2] = PgParamVal(false, col2Buf.ptr, 8);
        }

        // Column 3: latency_us (nullable when r % 11 == 0)
        if (r % 11 == 0) {
            vals[3] = PgParamVal(true, null, 0);
        } else {
            writeI32BE(col3Buf.ptr, cast(int)(50 + (r1 & 0x1FFFu)));
            vals[3] = PgParamVal(false, col3Buf.ptr, 4);
        }

        // Column 4: trace_blob (nullable when r % 5 == 0)
        if (r % 5 == 0) {
            vals[4] = PgParamVal(true, null, 0);
        } else {
            size_t blobLen = 16 + ((r0 >> 8) & 31);
            for (size_t k = 0; k < blobLen; k++) {
                col4Buf[k] = cast(ubyte)((r1 >> ((k & 7) * 8)) ^ (k * 19));
            }
            vals[4] = PgParamVal(false, col4Buf.ptr, blobLen);
        }

        // Column 5: ts_epoch
        writeU64BE(col5Buf.ptr, 788000000000000UL + r * 1000000UL);
        vals[5] = PgParamVal(false, col5Buf.ptr, 8);

        ulong bm = 0;
        for (uint c = 0; c < 6; c++) {
            if (vals[c].isNull) bm |= (1UL << c);
        }
        expectedNullXor = fnv1a64(expectedNullXor, bm);

        writeDataRow(&be, vals.ptr, 6);
    }

    writeCommandComplete(&be, "SELECT 256", 10);
    writeReadyForQuery(&be, 'I');
    if (be.err) return 0xDEAD0004UL;

    // Decode & verify entire backend stream
    size_t pos = 0;
    uint dataRowsSeen = 0;
    ushort parsedColsCount = 0;
    PgColDesc[MAX_COLS] parsedCols;
    ulong h = 14695981039346656037UL;
    ulong actualNullXor = 0;
    bool seenReady = false;

    while (pos < be.pos) {
        PgFrameView fv;
        if (!readPgFrame(beBuf, be.pos, pos, false, &fv) || !fv.valid) {
            return 0xDEAD0005UL;
        }
        pos = fv.nextOffset;
        h = fnv1a64(h, cast(ulong)fv.tag ^ (cast(ulong)fv.payloadLen << 16));

        if (fv.tag == 'T') {
            if (!parseRowDescription(fv.payload, fv.payloadLen, parsedCols.ptr, MAX_COLS, &parsedColsCount)) {
                return 0xDEAD0006UL;
            }
            if (parsedColsCount != 6) return 0xDEAD0007UL;
            for (ushort c = 0; c < parsedColsCount; c++) {
                h = fnv1a64(h, cast(ulong)parsedCols[c].typeOid ^ (cast(ulong)parsedCols[c].nameLen << 32));
            }
        } else if (fv.tag == 'D') {
            PgRowSummary sum;
            if (!parseDataRow(fv.payload, fv.payloadLen, &sum) || !sum.valid) {
                return 0xDEAD0008UL;
            }
            if (sum.colCount != parsedColsCount) return 0xDEAD0009UL;
            actualNullXor = fnv1a64(actualNullXor, sum.nullBitmap);
            h = fnv1a64(h, sum.valueHash ^ sum.nullBitmap ^ cast(ulong)sum.nonNullBytes);
            dataRowsSeen++;
        } else if (fv.tag == 'C') {
            int tagLen = simdFindNul(fv.payload, fv.payloadLen);
            if (tagLen != 10) return 0xDEAD000AUL;
            h = fnv1a64(h, cast(ulong)tagLen);
        } else if (fv.tag == 'Z') {
            if (fv.payloadLen != 1 || fv.payload[0] != 'I') return 0xDEAD000BUL;
            seenReady = true;
        }
    }

    if (dataRowsSeen != ROW_COUNT || !seenReady || actualNullXor != expectedNullXor) {
        return 0xDEAD000CUL;
    }

    h = fnv1a64(h, cast(ulong)fe.pos ^ (cast(ulong)be.pos << 32));
    return h;
}
