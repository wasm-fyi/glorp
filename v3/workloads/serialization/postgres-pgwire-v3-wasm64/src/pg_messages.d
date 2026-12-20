module pg_messages;

import pg_wire;

@nogc nothrow:

enum uint PG_PROTOCOL_3_0 = 196608u;

// Postgres Type OIDs
enum uint OID_BOOL        = 16u;
enum uint OID_BYTEA       = 17u;
enum uint OID_INT8        = 20u;
enum uint OID_INT4        = 23u;
enum uint OID_TEXT        = 25u;
enum uint OID_FLOAT8      = 701u;
enum uint OID_TIMESTAMPTZ = 1184u;

enum size_t MAX_COLS = 16;

struct PgColDesc {
    const(char)* name;
    size_t nameLen;
    uint tableOid;
    ushort attNum;
    uint typeOid;
    short typeLen;
    int typeMod;
    ushort formatCode; // 0 = text, 1 = binary
}

struct PgParamVal {
    bool isNull;
    const(ubyte)* data;
    size_t len;
}

struct PgRowSummary {
    ushort colCount;
    ulong nullBitmap; // bit i = 1 iff column i is NULL (-1)
    uint nonNullBytes;
    ulong valueHash;
    bool valid;
}

void writeStartupMessage(PgWriter* w, const(char)* user, size_t ulen, const(char)* db, size_t dlen) {
    w.beginStartup();
    w.putU32(PG_PROTOCOL_3_0);
    w.putCStr("user", 4);
    w.putCStr(user, ulen);
    w.putCStr("database", 8);
    w.putCStr(db, dlen);
    w.putCStr("client_encoding", 15);
    w.putCStr("UTF8", 4);
    w.putU8(0); // terminal NUL
    w.endFrame();
}

void writeParseMessage(
    PgWriter* w,
    const(char)* stmt, size_t slen,
    const(char)* query, size_t qlen,
    const(uint)* paramOids, ushort paramCount
) {
    w.beginMessage('P');
    w.putCStr(stmt, slen);
    w.putCStr(query, qlen);
    w.putU16(paramCount);
    for (ushort i = 0; i < paramCount; i++) {
        w.putU32(paramOids[i]);
    }
    w.endFrame();
}

void writeBindMessage(
    PgWriter* w,
    const(char)* portal, size_t plen,
    const(char)* stmt, size_t slen,
    const(ushort)* paramFmts, ushort fmtCount,
    const(PgParamVal)* params, ushort paramCount,
    const(ushort)* resFmts, ushort resFmtCount
) {
    w.beginMessage('B');
    w.putCStr(portal, plen);
    w.putCStr(stmt, slen);
    w.putU16(fmtCount);
    for (ushort i = 0; i < fmtCount; i++) w.putU16(paramFmts[i]);
    w.putU16(paramCount);
    for (ushort i = 0; i < paramCount; i++) {
        if (params[i].isNull) {
            w.putI32(-1);
        } else {
            w.putI32(cast(int)params[i].len);
            w.putBytes(params[i].data, params[i].len);
        }
    }
    w.putU16(resFmtCount);
    for (ushort i = 0; i < resFmtCount; i++) w.putU16(resFmts[i]);
    w.endFrame();
}

void writeExecuteMessage(PgWriter* w, const(char)* portal, size_t plen, uint maxRows) {
    w.beginMessage('E');
    w.putCStr(portal, plen);
    w.putU32(maxRows);
    w.endFrame();
}

void writeSyncMessage(PgWriter* w) {
    w.beginMessage('S');
    w.endFrame();
}

void writeRowDescription(PgWriter* w, const(PgColDesc)* cols, ushort count) {
    w.beginMessage('T');
    w.putU16(count);
    for (ushort i = 0; i < count; i++) {
        w.putCStr(cols[i].name, cols[i].nameLen);
        w.putU32(cols[i].tableOid);
        w.putU16(cols[i].attNum);
        w.putU32(cols[i].typeOid);
        w.putI16(cols[i].typeLen);
        w.putI32(cols[i].typeMod);
        w.putU16(cols[i].formatCode);
    }
    w.endFrame();
}

void writeDataRow(PgWriter* w, const(PgParamVal)* cols, ushort count) {
    w.beginMessage('D');
    w.putU16(count);
    for (ushort i = 0; i < count; i++) {
        if (cols[i].isNull) {
            w.putI32(-1);
        } else {
            w.putI32(cast(int)cols[i].len);
            w.putBytes(cols[i].data, cols[i].len);
        }
    }
    w.endFrame();
}

void writeCommandComplete(PgWriter* w, const(char)* tagStr, size_t len) {
    w.beginMessage('C');
    w.putCStr(tagStr, len);
    w.endFrame();
}

void writeReadyForQuery(PgWriter* w, ubyte txStatus) {
    w.beginMessage('Z');
    w.putU8(txStatus); // 'I', 'T', 'E'
    w.endFrame();
}

bool parseRowDescription(
    const(ubyte)* payload, size_t len,
    PgColDesc* outCols, size_t maxCols, ushort* outCount
) {
    if (len < 2) return false;
    ushort count = readU16BE(payload);
    if (count > maxCols) return false;
    size_t pos = 2;
    for (ushort i = 0; i < count; i++) {
        int nlen = simdFindNul(payload + pos, len - pos);
        if (nlen < 0) return false;
        outCols[i].name = cast(const(char)*)(payload + pos);
        outCols[i].nameLen = cast(size_t)nlen;
        pos += cast(size_t)nlen + 1;
        if (pos + 18 > len) return false;
        outCols[i].tableOid = readU32BE(payload + pos);
        outCols[i].attNum = readU16BE(payload + pos + 4);
        outCols[i].typeOid = readU32BE(payload + pos + 6);
        outCols[i].typeLen = cast(short)readU16BE(payload + pos + 10);
        outCols[i].typeMod = readI32BE(payload + pos + 12);
        outCols[i].formatCode = readU16BE(payload + pos + 16);
        pos += 18;
    }
    *outCount = count;
    return pos == len;
}

bool parseDataRow(const(ubyte)* payload, size_t len, PgRowSummary* outRow) {
    outRow.valid = false;
    if (len < 2) return false;
    ushort count = readU16BE(payload);
    if (count > MAX_COLS) return false;

    size_t pos = 2;
    ulong nullBm = 0;
    uint totalBytes = 0;
    ulong vh = 14695981039346656037UL;

    for (ushort i = 0; i < count; i++) {
        if (pos + 4 > len) return false;
        int colLen = readI32BE(payload + pos);
        pos += 4;
        if (colLen == -1) {
            nullBm |= (1UL << i);
        } else if (colLen < -1) {
            return false; // invalid negative length
        } else {
            size_t ulen = cast(size_t)colLen;
            if (pos + ulen > len) return false;
            totalBytes += cast(uint)ulen;
            vh ^= simdSumBytes(payload + pos, ulen);
            vh *= 1099511628211UL;
            pos += ulen;
        }
    }
    if (pos != len) return false;
    outRow.colCount = count;
    outRow.nullBitmap = nullBm;
    outRow.nonNullBytes = totalBytes;
    outRow.valueHash = vh;
    outRow.valid = true;
    return true;
}
