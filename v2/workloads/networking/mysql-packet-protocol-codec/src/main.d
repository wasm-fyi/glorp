module main;

import lenenc;
import packet;
import resultset;

@nogc nothrow:

extern(C) void* memcpy(void* dst, const void* src, size_t n);

__gshared ubyte[131072] g_wire = void;
__gshared ubyte[65536]  g_scratch = void;
__gshared SequenceReassembler g_reasm = void;
__gshared ColumnDef41[MAX_COLS] g_cols = void;

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

size_t emitPacket(ubyte* wire, size_t pos, const(ubyte)* payload, size_t plen, ubyte* seq, uint splitThresh) {
    size_t off = 0;
    while (true) {
        size_t chunk = plen - off;
        if (chunk > splitThresh) chunk = splitThresh;
        encodePacketHeader(wire + pos, cast(uint)chunk, *seq);
        *seq = cast(ubyte)(*seq + 1);
        pos += 4;
        if (chunk > 0) {
            memcpy(wire + pos, payload + off, chunk);
            pos += chunk;
            off += chunk;
        }
        if (chunk < splitThresh) break;
    }
    return pos;
}

size_t buildColumnDefPayload(ubyte* dst, const(char)* tbl, const(char)* col, MysqlFieldType ftype, uint colLen) {
    size_t pos = 0;
    const(ubyte)* defStr = cast(const(ubyte)*)"def";
    const(ubyte)* dbStr  = cast(const(ubyte)*)"glorp_db";
    pos += writeLenEncBytes(dst + pos, defStr, 3);
    pos += writeLenEncBytes(dst + pos, dbStr, 8);
    size_t tlen = 0; while (tbl[tlen] != 0) tlen++;
    size_t clen = 0; while (col[clen] != 0) clen++;
    pos += writeLenEncBytes(dst + pos, cast(const(ubyte)*)tbl, tlen);
    pos += writeLenEncBytes(dst + pos, cast(const(ubyte)*)tbl, tlen);
    pos += writeLenEncBytes(dst + pos, cast(const(ubyte)*)col, clen);
    pos += writeLenEncBytes(dst + pos, cast(const(ubyte)*)col, clen);
    pos += writeLenEncInt(dst + pos, 0x0C);
    pos += writeU16LE(dst + pos, 255); // utf8mb4_0900_ai_ci
    pos += writeU32LE(dst + pos, colLen);
    dst[pos++] = cast(ubyte)ftype;
    pos += writeU16LE(dst + pos, 0x0001);
    dst[pos++] = 0;
    pos += writeU16LE(dst + pos, 0);
    return pos;
}

size_t buildMysqlSession(ubyte* wire, uint round, uint splitThresh) {
    size_t wpos = 0;
    ubyte seq = 0;
    uint caps = MysqlCap.LONG_PASSWORD | MysqlCap.PROTOCOL_41 | MysqlCap.SECURE_CONNECTION |
                MysqlCap.PLUGIN_AUTH | MysqlCap.DEPRECATE_EOF | MysqlCap.SESSION_TRACK;

    // 1. HandshakeV10
    {
        size_t p = 0;
        g_scratch[p++] = 10;
        const(char)* ver = "8.0.41-glorp";
        for (size_t i = 0; ver[i] != 0; ++i) g_scratch[p++] = cast(ubyte)ver[i];
        g_scratch[p++] = 0;
        p += writeU32LE(g_scratch.ptr + p, 1000 + round);
        for (size_t i = 0; i < 8; ++i) g_scratch[p++] = cast(ubyte)(0x31 + i);
        g_scratch[p++] = 0;
        p += writeU16LE(g_scratch.ptr + p, cast(ushort)(caps & 0xFFFFu));
        g_scratch[p++] = 255;
        p += writeU16LE(g_scratch.ptr + p, 0x0002);
        p += writeU16LE(g_scratch.ptr + p, cast(ushort)(caps >> 16));
        g_scratch[p++] = 21;
        for (size_t i = 0; i < 10; ++i) g_scratch[p++] = 0;
        wpos = emitPacket(wire, wpos, g_scratch.ptr, p, &seq, splitThresh);
    }

    // 2. OK Packet
    {
        size_t p = 0;
        g_scratch[p++] = 0x00;
        p += writeLenEncInt(g_scratch.ptr + p, 1);
        p += writeLenEncInt(g_scratch.ptr + p, 275 + round);
        p += writeU16LE(g_scratch.ptr + p, 0x0002);
        p += writeU16LE(g_scratch.ptr + p, 0);
        wpos = emitPacket(wire, wpos, g_scratch.ptr, p, &seq, splitThresh);
    }

    // 3. Binary Resultset: 6 columns + 32 rows (with NULL bitmap + signed TINY/SHORT/LONG + DATETIME + multi-packet large VARCHAR)
    {
        size_t p = writeLenEncInt(g_scratch.ptr, 6);
        wpos = emitPacket(wire, wpos, g_scratch.ptr, p, &seq, splitThresh);

        p = buildColumnDefPayload(g_scratch.ptr, "metrics", "id", MysqlFieldType.LONGLONG, 20);
        wpos = emitPacket(wire, wpos, g_scratch.ptr, p, &seq, splitThresh);
        p = buildColumnDefPayload(g_scratch.ptr, "metrics", "delta_tiny", MysqlFieldType.TINY, 4);
        wpos = emitPacket(wire, wpos, g_scratch.ptr, p, &seq, splitThresh);
        p = buildColumnDefPayload(g_scratch.ptr, "metrics", "delta_short", MysqlFieldType.SHORT, 6);
        wpos = emitPacket(wire, wpos, g_scratch.ptr, p, &seq, splitThresh);
        p = buildColumnDefPayload(g_scratch.ptr, "metrics", "latency_us", MysqlFieldType.LONG, 11);
        wpos = emitPacket(wire, wpos, g_scratch.ptr, p, &seq, splitThresh);
        p = buildColumnDefPayload(g_scratch.ptr, "metrics", "recorded_at", MysqlFieldType.DATETIME, 19);
        wpos = emitPacket(wire, wpos, g_scratch.ptr, p, &seq, splitThresh);
        p = buildColumnDefPayload(g_scratch.ptr, "metrics", "trace_blob", MysqlFieldType.VARCHAR, 4096);
        wpos = emitPacket(wire, wpos, g_scratch.ptr, p, &seq, splitThresh);

        for (uint r = 0; r < 32; ++r) {
            p = 0;
            g_scratch[p++] = 0x00; // Binary Resultset Row marker
            // NULL bitmap for 6 cols + 2 offset bits => 1 byte
            ubyte nullBmp = 0;
            if ((r % 5) == 4) nullBmp |= (1 << (1 + 2)); // col 1 NULL
            if ((r % 7) == 6) nullBmp |= (1 << (5 + 2)); // col 5 NULL
            g_scratch[p++] = nullBmp;

            p += writeU64LE(g_scratch.ptr + p, (cast(ulong)round << 16) + r + 1);
            if ((nullBmp & (1 << 3)) == 0) {
                g_scratch[p++] = cast(ubyte)(-cast(int)(r & 31) - 1); // negative TINY
            }
            p += writeU16LE(g_scratch.ptr + p, cast(ushort)(-cast(int)(r * 13 + 7))); // negative SHORT
            p += writeU32LE(g_scratch.ptr + p, cast(uint)((r & 1) ? -cast(int)(r * 97) : cast(int)(r * 1500)));

            // DATETIME (7 bytes: year u16, month, day, hour, min, sec)
            g_scratch[p++] = 7;
            p += writeU16LE(g_scratch.ptr + p, 2026);
            g_scratch[p++] = 12;
            g_scratch[p++] = cast(ubyte)(1 + (r % 28));
            g_scratch[p++] = cast(ubyte)(r % 24);
            g_scratch[p++] = cast(ubyte)((r * 7) % 60);
            g_scratch[p++] = cast(ubyte)((r * 13) % 60);

            if ((nullBmp & (1 << 7)) == 0) {
                // Make every 8th row exceed splitThresh (1024) to force multi-packet sequence reassembly!
                size_t blobLen = ((r & 7) == 7) ? 1400 : (32 + r * 3);
                p += writeLenEncInt(g_scratch.ptr + p, blobLen);
                for (size_t k = 0; k < blobLen; ++k) {
                    g_scratch[p++] = cast(ubyte)((k * 29 + r + round) & 0xFFu);
                }
            }
            wpos = emitPacket(wire, wpos, g_scratch.ptr, p, &seq, splitThresh);
        }

        // EOF / OK terminator
        p = 0;
        g_scratch[p++] = 0xFE;
        p += writeLenEncInt(g_scratch.ptr + p, 0);
        p += writeLenEncInt(g_scratch.ptr + p, 0);
        p += writeU16LE(g_scratch.ptr + p, 0x0002);
        p += writeU16LE(g_scratch.ptr + p, 0);
        wpos = emitPacket(wire, wpos, g_scratch.ptr, p, &seq, splitThresh);
    }

    // 4. ERR Packet
    {
        size_t p = 0;
        g_scratch[p++] = 0xFF;
        p += writeU16LE(g_scratch.ptr + p, 1213); // ER_LOCK_DEADLOCK
        g_scratch[p++] = '#';
        const(char)* st = "40001";
        for (size_t i = 0; i < 5; ++i) g_scratch[p++] = cast(ubyte)st[i];
        const(char)* msg = "Deadlock found when trying to get lock";
        for (size_t i = 0; msg[i] != 0; ++i) g_scratch[p++] = cast(ubyte)msg[i];
        wpos = emitPacket(wire, wpos, g_scratch.ptr, p, &seq, splitThresh);
    }

    return wpos;
}

extern(C) ulong benchmark() {
    ulong checksum = 14695981039346656037UL;
    enum uint SPLIT_THRESH = 1024u;
    uint caps = MysqlCap.LONG_PASSWORD | MysqlCap.PROTOCOL_41 | MysqlCap.SECURE_CONNECTION |
                MysqlCap.PLUGIN_AUTH | MysqlCap.DEPRECATE_EOF | MysqlCap.SESSION_TRACK;

    for (uint round = 0; round < 10; ++round) {
        size_t wlen = buildMysqlSession(g_wire.ptr, round, SPLIT_THRESH);
        reasmInit(&g_reasm, SPLIT_THRESH);
        size_t wpos = 0;
        ubyte seqStart = 0;

        // 1. Handshake
        if (!reasmReadMessage(&g_reasm, g_wire.ptr, wlen, &wpos, &seqStart)) return 0xDEAD0001UL;
        HandshakeV10 hs;
        if (!parseHandshakeV10(g_reasm.buf.ptr, g_reasm.len, &hs)) return 0xDEAD0002UL;
        checksum = fnv1a64(checksum, hs.capabilityFlags ^ hs.connId);

        // 2. OK
        if (!reasmReadMessage(&g_reasm, g_wire.ptr, wlen, &wpos, &seqStart)) return 0xDEAD0003UL;
        OkPacket ok;
        if (!parseOkPacket(g_reasm.buf.ptr, g_reasm.len, caps, &ok)) return 0xDEAD0004UL;
        checksum = fnv1a64(checksum, ok.lastInsertId ^ ok.statusFlags);

        // 3. Column count + defs
        if (!reasmReadMessage(&g_reasm, g_wire.ptr, wlen, &wpos, &seqStart)) return 0xDEAD0005UL;
        Cursor cc = Cursor(g_reasm.buf.ptr, g_reasm.len, 0);
        ulong colCount = 0;
        bool colNull = false;
        if (!cc.readLenEncInt(&colCount, &colNull) || colCount > MAX_COLS) return 0xDEAD0006UL;

        for (size_t c = 0; c < cast(size_t)colCount; ++c) {
            if (!reasmReadMessage(&g_reasm, g_wire.ptr, wlen, &wpos, &seqStart)) return 0xDEAD0007UL;
            if (!parseColumnDef41(g_reasm.buf.ptr, g_reasm.len, &g_cols[c])) return 0xDEAD0008UL;
            checksum = fnv1a64(checksum, g_cols[c].nameHash ^ g_cols[c].columnLength);
        }

        // 4. Rows until EOF/OK (0xFE)
        while (reasmReadMessage(&g_reasm, g_wire.ptr, wlen, &wpos, &seqStart)) {
            if (g_reasm.len > 0 && g_reasm.buf[0] == 0xFE && g_reasm.len < 16) {
                OkPacket eofOk;
                if (!parseOkPacket(g_reasm.buf.ptr, g_reasm.len, caps, &eofOk)) return 0xDEAD0009UL;
                checksum = fnv1a64(checksum, eofOk.statusFlags);
                break;
            }
            RowSummary rsum;
            if (!parseBinaryRow(g_reasm.buf.ptr, g_reasm.len, g_cols.ptr, cast(size_t)colCount, &rsum)) {
                return 0xDEAD000AUL;
            }
            checksum = fnv1a64(checksum, cast(ulong)rsum.signedSum);
            checksum = fnv1a64(checksum, rsum.blobHash ^ (cast(ulong)rsum.nonNullCols << 32) ^ rsum.nullCols);
        }

        // 5. ERR packet
        if (!reasmReadMessage(&g_reasm, g_wire.ptr, wlen, &wpos, &seqStart)) return 0xDEAD000BUL;
        ErrPacket err;
        if (!parseErrPacket(g_reasm.buf.ptr, g_reasm.len, caps, &err)) return 0xDEAD000CUL;
        checksum = fnv1a64(checksum, (cast(ulong)err.errorCode << 16) | err.msgLen);
        checksum = fnv1a64(checksum, (cast(ulong)g_reasm.packetsAssembled << 32) | g_reasm.fragmentsMerged);
    }

    return checksum;
}
