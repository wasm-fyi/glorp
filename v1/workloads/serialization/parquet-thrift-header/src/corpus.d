module corpus;

import thrift_compact;
import parquet_types;

extern(C) @nogc nothrow:

private ulong nextRng(ulong* s) {
    *s += 0x9e3779b97f4a7c15UL;
    ulong z = *s;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private void addGroupSchema(FileMetaData* fm, const(char)* name, int rep, int numChildren, int conv, int fieldId) {
    SchemaElement* se = &fm.schema[fm.numSchema++];
    memset(se, 0, SchemaElement.sizeof);
    setSmallStr(&se.name, name);
    if (rep >= 0) { se.hasRepetition = true; se.repetitionType = rep; }
    se.hasNumChildren = true; se.numChildren = numChildren;
    if (conv >= 0) { se.hasConvertedType = true; se.convertedType = conv; }
    if (fieldId >= 0) { se.hasFieldId = true; se.fieldId = fieldId; }
}

private void addLeafSchema(
    FileMetaData* fm,
    const(char)* name,
    int physType,
    int rep,
    int conv,
    int typeLen,
    int scale,
    int prec,
    int fieldId
) {
    SchemaElement* se = &fm.schema[fm.numSchema++];
    memset(se, 0, SchemaElement.sizeof);
    setSmallStr(&se.name, name);
    se.hasType = true; se.type = physType;
    se.hasRepetition = true; se.repetitionType = rep;
    if (typeLen > 0) { se.hasTypeLength = true; se.typeLength = typeLen; }
    if (conv >= 0) { se.hasConvertedType = true; se.convertedType = conv; }
    if (prec > 0) { se.hasScale = true; se.scale = scale; se.hasPrecision = true; se.precision = prec; }
    if (fieldId >= 0) { se.hasFieldId = true; se.fieldId = fieldId; }
}

// Build a realistic analytics Parquet FileMetaData with nested Dremel schema
// (root -> 6 top-level fields, including nested struct `order` and repeated list `line_items` -> 10 leaf columns)
// and 5 RowGroups with rich ColumnMetaData, Statistics, PageEncodingStats, and SortingColumns.
void buildParquetFileMetaData(FileMetaData* fm, int variant, ulong* rng) {
    memset(fm, 0, FileMetaData.sizeof);
    fm.versionNum = 2;

    // 1. Hierarchical Dremel Schema (14 SchemaElements, 10 leaf columns):
    // root (num_children=6)
    //   0: event_id (INT64, REQUIRED)
    //   1: event_ts (INT64, REQUIRED, TIMESTAMP_MILLIS)
    //   2: tenant (BYTE_ARRAY, OPTIONAL, UTF8)
    //   3: amount_dec (FIXED_LEN_BYTE_ARRAY(16), OPTIONAL, DECIMAL(18,4))
    //   4: order (GROUP, OPTIONAL, num_children=3)
    //        order_id (INT64, REQUIRED)
    //        region (BYTE_ARRAY, OPTIONAL, UTF8)
    //        priority (INT32, REQUIRED, INT_32)
    //   5: line_items (GROUP, OPTIONAL, LIST, num_children=1)
    //        list (GROUP, REPEATED, num_children=1)
    //          element (GROUP, OPTIONAL, num_children=3)
    //            sku (BYTE_ARRAY, REQUIRED, UTF8)
    //            unit_price (DOUBLE, REQUIRED)
    //            qty (INT32, OPTIONAL)
    addGroupSchema(fm, "analytics_events", -1, 6, PQ_CONV_NONE, -1);
    addLeafSchema(fm, "event_id",   PQ_TYPE_INT64,                PQ_REP_REQUIRED, PQ_CONV_NONE,             0, 0,  0, 1);
    addLeafSchema(fm, "event_ts",   PQ_TYPE_INT64,                PQ_REP_REQUIRED, PQ_CONV_TIMESTAMP_MILLIS, 0, 0,  0, 2);
    addLeafSchema(fm, "tenant",     PQ_TYPE_BYTE_ARRAY,           PQ_REP_OPTIONAL, PQ_CONV_UTF8,             0, 0,  0, 3);
    addLeafSchema(fm, "amount_dec", PQ_TYPE_FIXED_LEN_BYTE_ARRAY, PQ_REP_OPTIONAL, PQ_CONV_DECIMAL,         16, 4, 18, 4);

    addGroupSchema(fm, "order", PQ_REP_OPTIONAL, 3, PQ_CONV_NONE, 5);
    addLeafSchema(fm, "order_id", PQ_TYPE_INT64,      PQ_REP_REQUIRED, PQ_CONV_NONE,   0, 0, 0, 51);
    addLeafSchema(fm, "region",   PQ_TYPE_BYTE_ARRAY, PQ_REP_OPTIONAL, PQ_CONV_UTF8,   0, 0, 0, 52);
    addLeafSchema(fm, "priority", PQ_TYPE_INT32,      PQ_REP_REQUIRED, PQ_CONV_INT_32, 0, 0, 0, 53);

    addGroupSchema(fm, "line_items", PQ_REP_OPTIONAL, 1, PQ_CONV_LIST, 6);
    addGroupSchema(fm, "list",       PQ_REP_REPEATED, 1, PQ_CONV_NONE, -1);
    addGroupSchema(fm, "element",    PQ_REP_OPTIONAL, 3, PQ_CONV_NONE, -1);
    addLeafSchema(fm, "sku",        PQ_TYPE_BYTE_ARRAY, PQ_REP_REQUIRED, PQ_CONV_UTF8, 0, 0, 0, 61);
    addLeafSchema(fm, "unit_price", PQ_TYPE_DOUBLE,     PQ_REP_REQUIRED, PQ_CONV_NONE, 0, 0, 0, 62);
    addLeafSchema(fm, "qty",        PQ_TYPE_INT32,      PQ_REP_OPTIONAL, PQ_CONV_NONE, 0, 0, 0, 63);

    immutable int[10] colTypes = [
        PQ_TYPE_INT64, PQ_TYPE_INT64, PQ_TYPE_BYTE_ARRAY, PQ_TYPE_FIXED_LEN_BYTE_ARRAY,
        PQ_TYPE_INT64, PQ_TYPE_BYTE_ARRAY, PQ_TYPE_INT32,
        PQ_TYPE_BYTE_ARRAY, PQ_TYPE_DOUBLE, PQ_TYPE_INT32
    ];

    immutable int[4] codecs = [PQ_CODEC_ZSTD, PQ_CODEC_SNAPPY, PQ_CODEC_LZ4, PQ_CODEC_GZIP];

    long runningOffset = 4; // after initial PAR1 magic
    long totalRows = 0;

    fm.numRowGroups = 5;
    for (uint g = 0; g < fm.numRowGroups; g++) {
        RowGroup* rg = &fm.rowGroups[g];
        rg.numColumns = 10;
        rg.numRows = 65536 + cast(long)(nextRng(rng) % 65536UL);
        rg.hasFileOffset = true;
        rg.fileOffset = runningOffset;
        rg.hasOrdinal = true;
        rg.ordinal = cast(short)g;

        rg.numSortingCols = 2;
        rg.sortingCols[0].columnIdx = 0;
        rg.sortingCols[0].descending = false;
        rg.sortingCols[0].nullsFirst = false;
        rg.sortingCols[1].columnIdx = 1;
        rg.sortingCols[1].descending = (variant & 1) != 0;
        rg.sortingCols[1].nullsFirst = true;

        long rgUncomp = 0;
        long rgComp = 0;

        for (uint c = 0; c < rg.numColumns; c++) {
            ColumnChunk* cc = &rg.columns[c];
            cc.hasFilePath = false;
            cc.fileOffset = runningOffset;
            cc.hasMetaData = true;

            ColumnMetaData* cm = &cc.metaData;
            cm.type = colTypes[c];
            cm.codec = codecs[(c + g + cast(uint)variant) & 3u];
            cm.numValues = rg.numRows + ((c >= 7) ? (rg.numRows * 2) : 0);

            long uncomp = cm.numValues * (colTypes[c] == PQ_TYPE_BYTE_ARRAY ? 24 : 8);
            long comp = (uncomp * (40 + cast(long)(nextRng(rng) % 45UL))) / 100;
            cm.totalUncompressedSize = uncomp;
            cm.totalCompressedSize = comp;

            // Encodings list
            cm.numEncodings = 3;
            cm.encodings[0] = PQ_ENC_RLE_DICTIONARY;
            cm.encodings[1] = PQ_ENC_RLE;
            cm.encodings[2] = (colTypes[c] == PQ_TYPE_INT64) ? PQ_ENC_DELTA_BINARY_PACKED : PQ_ENC_PLAIN;

            // Path in schema
            if (c < 4) {
                cm.pathLen = 1;
                if (c == 0) setSmallStr(&cm.pathInSchema[0], "event_id");
                else if (c == 1) setSmallStr(&cm.pathInSchema[0], "event_ts");
                else if (c == 2) setSmallStr(&cm.pathInSchema[0], "tenant");
                else setSmallStr(&cm.pathInSchema[0], "amount_dec");
            } else if (c < 7) {
                cm.pathLen = 2;
                setSmallStr(&cm.pathInSchema[0], "order");
                if (c == 4) setSmallStr(&cm.pathInSchema[1], "order_id");
                else if (c == 5) setSmallStr(&cm.pathInSchema[1], "region");
                else setSmallStr(&cm.pathInSchema[1], "priority");
            } else {
                cm.pathLen = 4;
                setSmallStr(&cm.pathInSchema[0], "line_items");
                setSmallStr(&cm.pathInSchema[1], "list");
                setSmallStr(&cm.pathInSchema[2], "element");
                if (c == 7) setSmallStr(&cm.pathInSchema[3], "sku");
                else if (c == 8) setSmallStr(&cm.pathInSchema[3], "unit_price");
                else setSmallStr(&cm.pathInSchema[3], "qty");
            }

            // Offsets
            cm.hasDictPageOffset = true;
            cm.dictionaryPageOffset = runningOffset;
            cm.dataPageOffset = runningOffset + 4096;
            if ((c & 1u) == 0) {
                cm.hasBloomFilterOffset = true;
                cm.bloomFilterOffset = runningOffset + comp + 128;
            }

            // Statistics (monotonic per row group on event_id & event_ts to exercise predicate pruning!)
            cm.statistics.present = true;
            cm.statistics.hasNullCount = true;
            cm.statistics.nullCount = (c == 2 && g == 3) ? rg.numRows : cast(long)(nextRng(rng) % 512UL);
            cm.statistics.hasDistinctCount = true;
            cm.statistics.distinctCount = 1000 + cast(long)(nextRng(rng) % 50000UL);
            cm.statistics.hasMinValue = true;
            cm.statistics.hasMaxValue = true;

            if (c == 0) {
                long lo = cast(long)(g * 1000000 + variant * 50000);
                long hi = lo + 950000;
                setSmallI64LE(&cm.statistics.minValue, lo);
                setSmallI64LE(&cm.statistics.maxValue, hi);
            } else if (c == 1) {
                long lo = 1700000000000L + cast(long)g * 86400000L;
                long hi = lo + 86399999L;
                setSmallI64LE(&cm.statistics.minValue, lo);
                setSmallI64LE(&cm.statistics.maxValue, hi);
            } else {
                long lo = cast(long)(nextRng(rng) & 0xffffUL);
                long hi = lo + 50000 + cast(long)(nextRng(rng) & 0xffffUL);
                setSmallI64LE(&cm.statistics.minValue, lo);
                setSmallI64LE(&cm.statistics.maxValue, hi);
            }

            // PageEncodingStats
            cm.numEncodingStats = 2;
            cm.encodingStats[0].pageType = PQ_PAGE_DICTIONARY_PAGE;
            cm.encodingStats[0].encoding = PQ_ENC_PLAIN;
            cm.encodingStats[0].count = 1;
            cm.encodingStats[1].pageType = PQ_PAGE_DATA_PAGE_V2;
            cm.encodingStats[1].encoding = PQ_ENC_RLE_DICTIONARY;
            cm.encodingStats[1].count = 8 + cast(int)(nextRng(rng) % 16UL);

            // Column/Offset Index references
            cc.hasOffsetIndex = true;
            cc.offsetIndexOffset = runningOffset + comp + 256;
            cc.offsetIndexLength = 384;
            cc.hasColumnIndex = true;
            cc.columnIndexOffset = runningOffset + comp + 640;
            cc.columnIndexLength = 512;

            runningOffset += comp + 2048;
            rgUncomp += uncomp;
            rgComp += comp;
        }

        rg.totalByteSize = rgUncomp;
        rg.hasTotalCompressedSize = true;
        rg.totalCompressedSize = rgComp;
        totalRows += rg.numRows;
    }

    fm.numRows = totalRows;

    // KeyValue metadata (Arrow schema tag, writer version, git sha)
    fm.numKvMeta = 3;
    setSmallStr(&fm.kvMeta[0].key, "parquet.writer.engine");
    fm.kvMeta[0].hasValue = true;
    setSmallStr(&fm.kvMeta[0].value, "glorp-parquet-d-1.0");
    setSmallStr(&fm.kvMeta[1].key, "ARROW:schema:version");
    fm.kvMeta[1].hasValue = true;
    setSmallStr(&fm.kvMeta[1].value, "17.0.0-ipc");
    setSmallStr(&fm.kvMeta[2].key, "glorp.partition.id");
    fm.kvMeta[2].hasValue = true;
    setSmallStr(&fm.kvMeta[2].value, (variant & 1) == 0 ? "part-00000-eu" : "part-00001-us");

    fm.hasCreatedBy = true;
    setSmallStr(&fm.createdBy, "glorp-parquet-cpp-compat 2.10");
}

void buildPageHeaderSample(PageHeader* ph, int kind, int seqIdx, ulong* rng) {
    memset(ph, 0, PageHeader.sizeof);
    ph.type = kind;
    ph.uncompressedPageSize = 32768 + cast(int)(nextRng(rng) % 98304UL);
    ph.compressedPageSize = (ph.uncompressedPageSize * 62) / 100;
    ph.hasCrc = true;
    ph.crc = cast(int)(nextRng(rng) & 0xffffffffUL);

    if (kind == PQ_PAGE_DICTIONARY_PAGE) {
        ph.hasDict = true;
        ph.dict.numValues = 256 + seqIdx * 37;
        ph.dict.encoding = PQ_ENC_PLAIN;
        ph.dict.hasIsSorted = true;
        ph.dict.isSorted = (seqIdx & 1) == 0;
    } else if (kind == PQ_PAGE_DATA_PAGE) {
        ph.hasDataV1 = true;
        ph.dataV1.numValues = 8192 + seqIdx * 512;
        ph.dataV1.encoding = PQ_ENC_RLE_DICTIONARY;
        ph.dataV1.defLevelEncoding = PQ_ENC_RLE;
        ph.dataV1.repLevelEncoding = PQ_ENC_RLE;
        ph.dataV1.statistics.present = true;
        ph.dataV1.statistics.hasNullCount = true;
        ph.dataV1.statistics.nullCount = cast(long)(nextRng(rng) % 128UL);
        ph.dataV1.statistics.hasMinValue = true;
        ph.dataV1.statistics.hasMaxValue = true;
        long lo = cast(long)(seqIdx * 10000);
        setSmallI64LE(&ph.dataV1.statistics.minValue, lo);
        setSmallI64LE(&ph.dataV1.statistics.maxValue, lo + 9999);
    } else {
        ph.hasDataV2 = true;
        ph.dataV2.numValues = 16384 + seqIdx * 256;
        ph.dataV2.numNulls = cast(int)(nextRng(rng) % 512UL);
        ph.dataV2.numRows = 8192;
        ph.dataV2.encoding = PQ_ENC_DELTA_BINARY_PACKED;
        ph.dataV2.defLevelsByteLen = 420;
        ph.dataV2.repLevelsByteLen = 210;
        ph.dataV2.hasIsCompressed = true;
        ph.dataV2.isCompressed = (seqIdx & 1) != 0;
        ph.dataV2.statistics.present = true;
        ph.dataV2.statistics.hasNullCount = true;
        ph.dataV2.statistics.nullCount = ph.dataV2.numNulls;
        ph.dataV2.statistics.hasDistinctCount = true;
        ph.dataV2.statistics.distinctCount = 4096;
        ph.dataV2.statistics.hasMinValue = true;
        ph.dataV2.statistics.hasMaxValue = true;
        long lo = -500000L + cast(long)seqIdx * 25000L;
        setSmallI64LE(&ph.dataV2.statistics.minValue, lo);
        setSmallI64LE(&ph.dataV2.statistics.maxValue, lo + 24000L);
    }
}

void buildOffsetIndexSample(OffsetIndex* oi, int variant, ulong* rng) {
    memset(oi, 0, OffsetIndex.sizeof);
    oi.numLocations = MAX_PAGE_LOCS;
    long off = 4096 + cast(long)variant * 1024;
    long row = 0;
    for (uint i = 0; i < oi.numLocations; i++) {
        int csz = 8192 + cast(int)(nextRng(rng) % 24576UL);
        oi.locations[i].offset = off;
        oi.locations[i].compressedPageSize = csz;
        oi.locations[i].firstRowIndex = row;
        off += csz + 64;
        row += 8192;
    }
}
