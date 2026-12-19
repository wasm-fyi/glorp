module resultset;

import lenenc;

@nogc nothrow:

enum MAX_COLS = 16;

struct ColumnDef41 {
    uint columnLength;
    ushort charset;
    ushort flags;
    MysqlFieldType fieldType;
    ubyte decimals;
    ulong nameHash;
}

struct RowSummary {
    uint nonNullCols;
    uint nullCols;
    long signedSum;
    ulong blobHash;
}

pragma(inline, true)
ulong fnvBytes(ulong h, const(ubyte)* p, size_t n) {
    for (size_t i = 0; i < n; ++i) {
        h ^= p[i];
        h *= 1099511628211UL;
    }
    return h;
}

bool parseColumnDef41(const(ubyte)* payload, size_t len, ColumnDef41* outCol) {
    Cursor c = Cursor(payload, len, 0);
    const(ubyte)* sp = null;
    size_t sl = 0;
    bool isNull = false;

    // catalog, schema, table, org_table, name, org_name (6 lenenc strings)
    ulong nh = 14695981039346656037UL;
    for (int i = 0; i < 6; ++i) {
        if (!c.readLenEncStr(&sp, &sl, &isNull)) return false;
        if (!isNull && sp !is null) {
            nh = fnvBytes(nh, sp, sl);
        }
    }
    outCol.nameHash = nh;

    ulong fixedLen = 0;
    if (!c.readLenEncInt(&fixedLen, &isNull) || fixedLen != 0x0C) return false;
    if (!c.has(10)) return false;
    outCol.charset = c.readU16();
    outCol.columnLength = c.readU32();
    outCol.fieldType = cast(MysqlFieldType)c.readU8();
    outCol.flags = c.readU16();
    outCol.decimals = c.readU8();
    return true;
}

// Decodes a MySQL Binary Protocol Resultset Row (0x00 header + NULL-bitmap offset by 2 bits + typed binary values).
bool parseBinaryRow(const(ubyte)* payload, size_t len, const(ColumnDef41)* cols, size_t numCols, RowSummary* outSum) {
    Cursor c = Cursor(payload, len, 0);
    if (!c.has(1) || c.readU8() != 0x00) return false;

    size_t nullBitmapLen = (numCols + 7 + 2) / 8;
    if (!c.has(nullBitmapLen)) return false;
    const(ubyte)* bitmap = c.ptr + c.pos;
    c.pos += nullBitmapLen;

    outSum.nonNullCols = 0;
    outSum.nullCols = 0;
    outSum.signedSum = 0;
    outSum.blobHash = 14695981039346656037UL;

    for (size_t i = 0; i < numCols; ++i) {
        // MySQL Binary Protocol Resultset NULL bitmap bit offset is (col_idx + 2)
        size_t bitPos = i + 2;
        bool isNull = ((bitmap[bitPos >> 3] >> (bitPos & 7)) & 1u) != 0;
        if (isNull) {
            outSum.nullCols += 1;
            continue;
        }
        outSum.nonNullCols += 1;

        final switch (cols[i].fieldType) {
            case MysqlFieldType.TINY:
                if (!c.has(1)) return false;
                // Sign-extend 8-bit integer to 64-bit
                long v8 = cast(long)cast(byte)c.readU8();
                outSum.signedSum += v8;
                break;

            case MysqlFieldType.SHORT:
                if (!c.has(2)) return false;
                long v16 = cast(long)cast(short)c.readU16();
                outSum.signedSum += v16;
                break;

            case MysqlFieldType.LONG:
                if (!c.has(4)) return false;
                long v32 = cast(long)cast(int)c.readU32();
                outSum.signedSum += v32;
                break;

            case MysqlFieldType.LONGLONG:
                if (!c.has(8)) return false;
                long v64 = cast(long)c.readU64();
                outSum.signedSum += v64;
                break;

            case MysqlFieldType.FLOAT:
                if (!c.has(4)) return false;
                outSum.signedSum += cast(int)c.readU32();
                break;

            case MysqlFieldType.DOUBLE:
                if (!c.has(8)) return false;
                outSum.blobHash ^= c.readU64();
                break;

            case MysqlFieldType.TIMESTAMP:
            case MysqlFieldType.DATETIME:
                if (!c.has(1)) return false;
                ubyte dtLen = c.readU8();
                if (!c.has(dtLen)) return false;
                outSum.blobHash = fnvBytes(outSum.blobHash, c.ptr + c.pos, dtLen);
                c.pos += dtLen;
                break;

            case MysqlFieldType.DECIMAL:
            case MysqlFieldType.NULL_T:
            case MysqlFieldType.VARCHAR:
            case MysqlFieldType.VAR_STRING:
            case MysqlFieldType.STRING:
                const(ubyte)* sp = null;
                size_t sl = 0;
                bool sNull = false;
                if (!c.readLenEncStr(&sp, &sl, &sNull)) return false;
                if (!sNull && sp !is null) {
                    outSum.blobHash = fnvBytes(outSum.blobHash, sp, sl);
                }
                break;
        }
    }
    return true;
}

bool parseTextRow(const(ubyte)* payload, size_t len, size_t numCols, RowSummary* outSum) {
    Cursor c = Cursor(payload, len, 0);
    outSum.nonNullCols = 0;
    outSum.nullCols = 0;
    outSum.signedSum = 0;
    outSum.blobHash = 14695981039346656037UL;

    for (size_t i = 0; i < numCols; ++i) {
        const(ubyte)* sp = null;
        size_t sl = 0;
        bool isNull = false;
        if (!c.readLenEncStr(&sp, &sl, &isNull)) return false;
        if (isNull) {
            outSum.nullCols += 1;
        } else {
            outSum.nonNullCols += 1;
            outSum.blobHash = fnvBytes(outSum.blobHash, sp, sl);
            outSum.signedSum += cast(long)sl;
        }
    }
    return true;
}
