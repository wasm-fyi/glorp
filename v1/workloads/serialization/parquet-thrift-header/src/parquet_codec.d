module parquet_codec;

import thrift_compact;
import parquet_types;

extern(C) @nogc nothrow:

// ---- Statistics ----

void encodeStatistics(TCompactWriter* w, const(Statistics)* s) {
    tcWriteStructBegin(w);
    if (s.hasNullCount)     tcWriteI64Field(w, 3, s.nullCount);
    if (s.hasDistinctCount) tcWriteI64Field(w, 4, s.distinctCount);
    if (s.hasMaxValue)      tcWriteBinaryField(w, 5, &s.maxValue.data[0], s.maxValue.len);
    if (s.hasMinValue)      tcWriteBinaryField(w, 6, &s.minValue.data[0], s.minValue.len);
    tcWriteStructEnd(w);
}

void decodeStatistics(TCompactReader* r, Statistics* s) {
    memset(s, 0, Statistics.sizeof);
    s.present = true;
    tcReadStructBegin(r);
    short fid;
    ubyte ft;
    while (tcReadFieldBegin(r, &fid, &ft)) {
        switch (fid) {
            case 3:
                s.hasNullCount = true;
                s.nullCount = tcReadI64(r);
                break;
            case 4:
                s.hasDistinctCount = true;
                s.distinctCount = tcReadI64(r);
                break;
            case 5:
                s.hasMaxValue = true;
                s.maxValue.len = tcReadBinaryInto(r, &s.maxValue.data[0], 32);
                break;
            case 6:
                s.hasMinValue = true;
                s.minValue.len = tcReadBinaryInto(r, &s.minValue.data[0], 32);
                break;
            default:
                tcSkipValue(r, ft, 0);
                break;
        }
    }
    tcReadStructEnd(r);
}

// ---- SchemaElement ----

void encodeSchemaElement(TCompactWriter* w, const(SchemaElement)* se) {
    tcWriteStructBegin(w);
    if (se.hasType)          tcWriteI32Field(w, 1, se.type);
    if (se.hasTypeLength)    tcWriteI32Field(w, 2, se.typeLength);
    if (se.hasRepetition)    tcWriteI32Field(w, 3, se.repetitionType);
    tcWriteBinaryField(w, 4, &se.name.data[0], se.name.len);
    if (se.hasNumChildren)   tcWriteI32Field(w, 5, se.numChildren);
    if (se.hasConvertedType) tcWriteI32Field(w, 6, se.convertedType);
    if (se.hasScale)         tcWriteI32Field(w, 7, se.scale);
    if (se.hasPrecision)     tcWriteI32Field(w, 8, se.precision);
    if (se.hasFieldId)       tcWriteI32Field(w, 9, se.fieldId);
    tcWriteStructEnd(w);
}

void decodeSchemaElement(TCompactReader* r, SchemaElement* se) {
    memset(se, 0, SchemaElement.sizeof);
    tcReadStructBegin(r);
    short fid;
    ubyte ft;
    while (tcReadFieldBegin(r, &fid, &ft)) {
        switch (fid) {
            case 1: se.hasType = true; se.type = tcReadI32(r); break;
            case 2: se.hasTypeLength = true; se.typeLength = tcReadI32(r); break;
            case 3: se.hasRepetition = true; se.repetitionType = tcReadI32(r); break;
            case 4: se.name.len = tcReadBinaryInto(r, &se.name.data[0], 32); break;
            case 5: se.hasNumChildren = true; se.numChildren = tcReadI32(r); break;
            case 6: se.hasConvertedType = true; se.convertedType = tcReadI32(r); break;
            case 7: se.hasScale = true; se.scale = tcReadI32(r); break;
            case 8: se.hasPrecision = true; se.precision = tcReadI32(r); break;
            case 9: se.hasFieldId = true; se.fieldId = tcReadI32(r); break;
            default: tcSkipValue(r, ft, 0); break;
        }
    }
    tcReadStructEnd(r);
}

// ---- PageEncodingStats ----

void encodePageEncodingStats(TCompactWriter* w, const(PageEncodingStats)* pes) {
    tcWriteStructBegin(w);
    tcWriteI32Field(w, 1, pes.pageType);
    tcWriteI32Field(w, 2, pes.encoding);
    tcWriteI32Field(w, 3, pes.count);
    tcWriteStructEnd(w);
}

void decodePageEncodingStats(TCompactReader* r, PageEncodingStats* pes) {
    memset(pes, 0, PageEncodingStats.sizeof);
    tcReadStructBegin(r);
    short fid;
    ubyte ft;
    while (tcReadFieldBegin(r, &fid, &ft)) {
        switch (fid) {
            case 1: pes.pageType = tcReadI32(r); break;
            case 2: pes.encoding = tcReadI32(r); break;
            case 3: pes.count = tcReadI32(r); break;
            default: tcSkipValue(r, ft, 0); break;
        }
    }
    tcReadStructEnd(r);
}

// ---- KeyValue ----

void encodeKeyValue(TCompactWriter* w, const(KeyValue)* kv) {
    tcWriteStructBegin(w);
    tcWriteBinaryField(w, 1, &kv.key.data[0], kv.key.len);
    if (kv.hasValue) tcWriteBinaryField(w, 2, &kv.value.data[0], kv.value.len);
    tcWriteStructEnd(w);
}

void decodeKeyValue(TCompactReader* r, KeyValue* kv) {
    memset(kv, 0, KeyValue.sizeof);
    tcReadStructBegin(r);
    short fid;
    ubyte ft;
    while (tcReadFieldBegin(r, &fid, &ft)) {
        switch (fid) {
            case 1: kv.key.len = tcReadBinaryInto(r, &kv.key.data[0], 32); break;
            case 2: kv.hasValue = true; kv.value.len = tcReadBinaryInto(r, &kv.value.data[0], 32); break;
            default: tcSkipValue(r, ft, 0); break;
        }
    }
    tcReadStructEnd(r);
}

// ---- ColumnMetaData ----

void encodeColumnMetaData(TCompactWriter* w, const(ColumnMetaData)* cm) {
    tcWriteStructBegin(w);
    tcWriteI32Field(w, 1, cm.type);

    tcWriteFieldHeader(w, 2, CT_LIST);
    tcWriteListBegin(w, CT_I32, cm.numEncodings);
    for (uint i = 0; i < cm.numEncodings; i++) {
        tcWriteI32(w, cm.encodings[i]);
    }

    tcWriteFieldHeader(w, 3, CT_LIST);
    tcWriteListBegin(w, CT_BINARY, cm.pathLen);
    for (uint i = 0; i < cm.pathLen; i++) {
        tcWriteBinary(w, &cm.pathInSchema[i].data[0], cm.pathInSchema[i].len);
    }

    tcWriteI32Field(w, 4, cm.codec);
    tcWriteI64Field(w, 5, cm.numValues);
    tcWriteI64Field(w, 6, cm.totalUncompressedSize);
    tcWriteI64Field(w, 7, cm.totalCompressedSize);
    tcWriteI64Field(w, 9, cm.dataPageOffset);
    if (cm.hasIndexPageOffset) tcWriteI64Field(w, 10, cm.indexPageOffset);
    if (cm.hasDictPageOffset)  tcWriteI64Field(w, 11, cm.dictionaryPageOffset);
    if (cm.statistics.present) {
        tcWriteFieldHeader(w, 12, CT_STRUCT);
        encodeStatistics(w, &cm.statistics);
    }
    if (cm.numEncodingStats > 0) {
        tcWriteFieldHeader(w, 13, CT_LIST);
        tcWriteListBegin(w, CT_STRUCT, cm.numEncodingStats);
        for (uint i = 0; i < cm.numEncodingStats; i++) {
            encodePageEncodingStats(w, &cm.encodingStats[i]);
        }
    }
    if (cm.hasBloomFilterOffset) tcWriteI64Field(w, 14, cm.bloomFilterOffset);
    tcWriteStructEnd(w);
}

void decodeColumnMetaData(TCompactReader* r, ColumnMetaData* cm) {
    memset(cm, 0, ColumnMetaData.sizeof);
    tcReadStructBegin(r);
    short fid;
    ubyte ft;
    while (tcReadFieldBegin(r, &fid, &ft)) {
        switch (fid) {
            case 1: cm.type = tcReadI32(r); break;
            case 2: {
                ubyte et; uint sz;
                tcReadListBegin(r, &et, &sz);
                cm.numEncodings = 0;
                for (uint i = 0; i < sz && !r.err; i++) {
                    int v = tcReadI32(r);
                    if (cm.numEncodings < MAX_ENCODINGS) cm.encodings[cm.numEncodings++] = v;
                }
                break;
            }
            case 3: {
                ubyte et; uint sz;
                tcReadListBegin(r, &et, &sz);
                cm.pathLen = 0;
                for (uint i = 0; i < sz && !r.err; i++) {
                    if (cm.pathLen < MAX_PATH_DEPTH) {
                        cm.pathInSchema[cm.pathLen].len = tcReadBinaryInto(r, &cm.pathInSchema[cm.pathLen].data[0], 32);
                        cm.pathLen++;
                    } else {
                        tcSkipValue(r, et, 0);
                    }
                }
                break;
            }
            case 4: cm.codec = tcReadI32(r); break;
            case 5: cm.numValues = tcReadI64(r); break;
            case 6: cm.totalUncompressedSize = tcReadI64(r); break;
            case 7: cm.totalCompressedSize = tcReadI64(r); break;
            case 9: cm.dataPageOffset = tcReadI64(r); break;
            case 10: cm.hasIndexPageOffset = true; cm.indexPageOffset = tcReadI64(r); break;
            case 11: cm.hasDictPageOffset = true; cm.dictionaryPageOffset = tcReadI64(r); break;
            case 12: decodeStatistics(r, &cm.statistics); break;
            case 13: {
                ubyte et; uint sz;
                tcReadListBegin(r, &et, &sz);
                cm.numEncodingStats = 0;
                for (uint i = 0; i < sz && !r.err; i++) {
                    if (cm.numEncodingStats < 4) {
                        decodePageEncodingStats(r, &cm.encodingStats[cm.numEncodingStats++]);
                    } else {
                        tcSkipValue(r, CT_STRUCT, 0);
                    }
                }
                break;
            }
            case 14: cm.hasBloomFilterOffset = true; cm.bloomFilterOffset = tcReadI64(r); break;
            default: tcSkipValue(r, ft, 0); break;
        }
    }
    tcReadStructEnd(r);
}

// ---- ColumnChunk ----

void encodeColumnChunk(TCompactWriter* w, const(ColumnChunk)* cc) {
    tcWriteStructBegin(w);
    if (cc.hasFilePath) tcWriteBinaryField(w, 1, &cc.filePath.data[0], cc.filePath.len);
    tcWriteI64Field(w, 2, cc.fileOffset);
    if (cc.hasMetaData) {
        tcWriteFieldHeader(w, 3, CT_STRUCT);
        encodeColumnMetaData(w, &cc.metaData);
    }
    if (cc.hasOffsetIndex) {
        tcWriteI64Field(w, 4, cc.offsetIndexOffset);
        tcWriteI32Field(w, 5, cc.offsetIndexLength);
    }
    if (cc.hasColumnIndex) {
        tcWriteI64Field(w, 6, cc.columnIndexOffset);
        tcWriteI32Field(w, 7, cc.columnIndexLength);
    }
    tcWriteStructEnd(w);
}

void decodeColumnChunk(TCompactReader* r, ColumnChunk* cc) {
    memset(cc, 0, ColumnChunk.sizeof);
    tcReadStructBegin(r);
    short fid;
    ubyte ft;
    while (tcReadFieldBegin(r, &fid, &ft)) {
        switch (fid) {
            case 1: cc.hasFilePath = true; cc.filePath.len = tcReadBinaryInto(r, &cc.filePath.data[0], 32); break;
            case 2: cc.fileOffset = tcReadI64(r); break;
            case 3: cc.hasMetaData = true; decodeColumnMetaData(r, &cc.metaData); break;
            case 4: cc.hasOffsetIndex = true; cc.offsetIndexOffset = tcReadI64(r); break;
            case 5: cc.offsetIndexLength = tcReadI32(r); break;
            case 6: cc.hasColumnIndex = true; cc.columnIndexOffset = tcReadI64(r); break;
            case 7: cc.columnIndexLength = tcReadI32(r); break;
            default: tcSkipValue(r, ft, 0); break;
        }
    }
    tcReadStructEnd(r);
}

// ---- SortingColumn & RowGroup ----

void encodeSortingColumn(TCompactWriter* w, const(SortingColumn)* sc) {
    tcWriteStructBegin(w);
    tcWriteI32Field(w, 1, sc.columnIdx);
    tcWriteBoolField(w, 2, sc.descending);
    tcWriteBoolField(w, 3, sc.nullsFirst);
    tcWriteStructEnd(w);
}

void decodeSortingColumn(TCompactReader* r, SortingColumn* sc) {
    memset(sc, 0, SortingColumn.sizeof);
    tcReadStructBegin(r);
    short fid;
    ubyte ft;
    while (tcReadFieldBegin(r, &fid, &ft)) {
        switch (fid) {
            case 1: sc.columnIdx = tcReadI32(r); break;
            case 2: sc.descending = tcReadBool(r); break;
            case 3: sc.nullsFirst = tcReadBool(r); break;
            default: tcSkipValue(r, ft, 0); break;
        }
    }
    tcReadStructEnd(r);
}

void encodeRowGroup(TCompactWriter* w, const(RowGroup)* rg) {
    tcWriteStructBegin(w);
    tcWriteFieldHeader(w, 1, CT_LIST);
    tcWriteListBegin(w, CT_STRUCT, rg.numColumns);
    for (uint i = 0; i < rg.numColumns; i++) {
        encodeColumnChunk(w, &rg.columns[i]);
    }
    tcWriteI64Field(w, 2, rg.totalByteSize);
    tcWriteI64Field(w, 3, rg.numRows);
    if (rg.numSortingCols > 0) {
        tcWriteFieldHeader(w, 4, CT_LIST);
        tcWriteListBegin(w, CT_STRUCT, rg.numSortingCols);
        for (uint i = 0; i < rg.numSortingCols; i++) {
            encodeSortingColumn(w, &rg.sortingCols[i]);
        }
    }
    if (rg.hasFileOffset)          tcWriteI64Field(w, 5, rg.fileOffset);
    if (rg.hasTotalCompressedSize) tcWriteI64Field(w, 6, rg.totalCompressedSize);
    if (rg.hasOrdinal)             tcWriteI16Field(w, 7, rg.ordinal);
    tcWriteStructEnd(w);
}

void decodeRowGroup(TCompactReader* r, RowGroup* rg) {
    memset(rg, 0, RowGroup.sizeof);
    tcReadStructBegin(r);
    short fid;
    ubyte ft;
    while (tcReadFieldBegin(r, &fid, &ft)) {
        switch (fid) {
            case 1: {
                ubyte et; uint sz;
                tcReadListBegin(r, &et, &sz);
                rg.numColumns = 0;
                for (uint i = 0; i < sz && !r.err; i++) {
                    if (rg.numColumns < MAX_COLS_PER_RG) {
                        decodeColumnChunk(r, &rg.columns[rg.numColumns++]);
                    } else {
                        tcSkipValue(r, CT_STRUCT, 0);
                    }
                }
                break;
            }
            case 2: rg.totalByteSize = tcReadI64(r); break;
            case 3: rg.numRows = tcReadI64(r); break;
            case 4: {
                ubyte et; uint sz;
                tcReadListBegin(r, &et, &sz);
                rg.numSortingCols = 0;
                for (uint i = 0; i < sz && !r.err; i++) {
                    if (rg.numSortingCols < MAX_SORT_COLS) {
                        decodeSortingColumn(r, &rg.sortingCols[rg.numSortingCols++]);
                    } else {
                        tcSkipValue(r, CT_STRUCT, 0);
                    }
                }
                break;
            }
            case 5: rg.hasFileOffset = true; rg.fileOffset = tcReadI64(r); break;
            case 6: rg.hasTotalCompressedSize = true; rg.totalCompressedSize = tcReadI64(r); break;
            case 7: rg.hasOrdinal = true; rg.ordinal = tcReadI16(r); break;
            default: tcSkipValue(r, ft, 0); break;
        }
    }
    tcReadStructEnd(r);
}

// ---- FileMetaData ----

void encodeFileMetaData(TCompactWriter* w, const(FileMetaData)* fm) {
    tcWriteStructBegin(w);
    tcWriteI32Field(w, 1, fm.versionNum);

    tcWriteFieldHeader(w, 2, CT_LIST);
    tcWriteListBegin(w, CT_STRUCT, fm.numSchema);
    for (uint i = 0; i < fm.numSchema; i++) {
        encodeSchemaElement(w, &fm.schema[i]);
    }

    tcWriteI64Field(w, 3, fm.numRows);

    tcWriteFieldHeader(w, 4, CT_LIST);
    tcWriteListBegin(w, CT_STRUCT, fm.numRowGroups);
    for (uint i = 0; i < fm.numRowGroups; i++) {
        encodeRowGroup(w, &fm.rowGroups[i]);
    }

    if (fm.numKvMeta > 0) {
        tcWriteFieldHeader(w, 5, CT_LIST);
        tcWriteListBegin(w, CT_STRUCT, fm.numKvMeta);
        for (uint i = 0; i < fm.numKvMeta; i++) {
            encodeKeyValue(w, &fm.kvMeta[i]);
        }
    }

    if (fm.hasCreatedBy) {
        tcWriteBinaryField(w, 6, &fm.createdBy.data[0], fm.createdBy.len);
    }

    tcWriteStructEnd(w);
}

void decodeFileMetaData(TCompactReader* r, FileMetaData* fm) {
    memset(fm, 0, FileMetaData.sizeof);
    tcReadStructBegin(r);
    short fid;
    ubyte ft;
    while (tcReadFieldBegin(r, &fid, &ft)) {
        switch (fid) {
            case 1: fm.versionNum = tcReadI32(r); break;
            case 2: {
                ubyte et; uint sz;
                tcReadListBegin(r, &et, &sz);
                fm.numSchema = 0;
                for (uint i = 0; i < sz && !r.err; i++) {
                    if (fm.numSchema < MAX_SCHEMA_ELEMS) {
                        decodeSchemaElement(r, &fm.schema[fm.numSchema++]);
                    } else {
                        tcSkipValue(r, CT_STRUCT, 0);
                    }
                }
                break;
            }
            case 3: fm.numRows = tcReadI64(r); break;
            case 4: {
                ubyte et; uint sz;
                tcReadListBegin(r, &et, &sz);
                fm.numRowGroups = 0;
                for (uint i = 0; i < sz && !r.err; i++) {
                    if (fm.numRowGroups < MAX_ROW_GROUPS) {
                        decodeRowGroup(r, &fm.rowGroups[fm.numRowGroups++]);
                    } else {
                        tcSkipValue(r, CT_STRUCT, 0);
                    }
                }
                break;
            }
            case 5: {
                ubyte et; uint sz;
                tcReadListBegin(r, &et, &sz);
                fm.numKvMeta = 0;
                for (uint i = 0; i < sz && !r.err; i++) {
                    if (fm.numKvMeta < MAX_KV_PAIRS) {
                        decodeKeyValue(r, &fm.kvMeta[fm.numKvMeta++]);
                    } else {
                        tcSkipValue(r, CT_STRUCT, 0);
                    }
                }
                break;
            }
            case 6:
                fm.hasCreatedBy = true;
                fm.createdBy.len = tcReadBinaryInto(r, &fm.createdBy.data[0], 32);
                break;
            default:
                tcSkipValue(r, ft, 0);
                break;
        }
    }
    tcReadStructEnd(r);
}

// ---- PageHeader (DataPage v1, DictionaryPage, DataPage v2) ----

void encodePageHeader(TCompactWriter* w, const(PageHeader)* ph) {
    tcWriteStructBegin(w);
    tcWriteI32Field(w, 1, ph.type);
    tcWriteI32Field(w, 2, ph.uncompressedPageSize);
    tcWriteI32Field(w, 3, ph.compressedPageSize);
    if (ph.hasCrc) tcWriteI32Field(w, 4, ph.crc);

    if (ph.hasDataV1) {
        tcWriteFieldHeader(w, 5, CT_STRUCT);
        tcWriteStructBegin(w);
        tcWriteI32Field(w, 1, ph.dataV1.numValues);
        tcWriteI32Field(w, 2, ph.dataV1.encoding);
        tcWriteI32Field(w, 3, ph.dataV1.defLevelEncoding);
        tcWriteI32Field(w, 4, ph.dataV1.repLevelEncoding);
        if (ph.dataV1.statistics.present) {
            tcWriteFieldHeader(w, 5, CT_STRUCT);
            encodeStatistics(w, &ph.dataV1.statistics);
        }
        tcWriteStructEnd(w);
    }

    if (ph.hasDict) {
        tcWriteFieldHeader(w, 7, CT_STRUCT);
        tcWriteStructBegin(w);
        tcWriteI32Field(w, 1, ph.dict.numValues);
        tcWriteI32Field(w, 2, ph.dict.encoding);
        if (ph.dict.hasIsSorted) tcWriteBoolField(w, 3, ph.dict.isSorted);
        tcWriteStructEnd(w);
    }

    if (ph.hasDataV2) {
        tcWriteFieldHeader(w, 8, CT_STRUCT);
        tcWriteStructBegin(w);
        tcWriteI32Field(w, 1, ph.dataV2.numValues);
        tcWriteI32Field(w, 2, ph.dataV2.numNulls);
        tcWriteI32Field(w, 3, ph.dataV2.numRows);
        tcWriteI32Field(w, 4, ph.dataV2.encoding);
        tcWriteI32Field(w, 5, ph.dataV2.defLevelsByteLen);
        tcWriteI32Field(w, 6, ph.dataV2.repLevelsByteLen);
        if (ph.dataV2.hasIsCompressed) tcWriteBoolField(w, 7, ph.dataV2.isCompressed);
        if (ph.dataV2.statistics.present) {
            tcWriteFieldHeader(w, 8, CT_STRUCT);
            encodeStatistics(w, &ph.dataV2.statistics);
        }
        tcWriteStructEnd(w);
    }

    tcWriteStructEnd(w);
}

void decodePageHeader(TCompactReader* r, PageHeader* ph) {
    memset(ph, 0, PageHeader.sizeof);
    tcReadStructBegin(r);
    short fid;
    ubyte ft;
    while (tcReadFieldBegin(r, &fid, &ft)) {
        switch (fid) {
            case 1: ph.type = tcReadI32(r); break;
            case 2: ph.uncompressedPageSize = tcReadI32(r); break;
            case 3: ph.compressedPageSize = tcReadI32(r); break;
            case 4: ph.hasCrc = true; ph.crc = tcReadI32(r); break;
            case 5: {
                ph.hasDataV1 = true;
                tcReadStructBegin(r);
                short sf; ubyte st;
                while (tcReadFieldBegin(r, &sf, &st)) {
                    switch (sf) {
                        case 1: ph.dataV1.numValues = tcReadI32(r); break;
                        case 2: ph.dataV1.encoding = tcReadI32(r); break;
                        case 3: ph.dataV1.defLevelEncoding = tcReadI32(r); break;
                        case 4: ph.dataV1.repLevelEncoding = tcReadI32(r); break;
                        case 5: decodeStatistics(r, &ph.dataV1.statistics); break;
                        default: tcSkipValue(r, st, 0); break;
                    }
                }
                tcReadStructEnd(r);
                break;
            }
            case 7: {
                ph.hasDict = true;
                tcReadStructBegin(r);
                short sf; ubyte st;
                while (tcReadFieldBegin(r, &sf, &st)) {
                    switch (sf) {
                        case 1: ph.dict.numValues = tcReadI32(r); break;
                        case 2: ph.dict.encoding = tcReadI32(r); break;
                        case 3: ph.dict.hasIsSorted = true; ph.dict.isSorted = tcReadBool(r); break;
                        default: tcSkipValue(r, st, 0); break;
                    }
                }
                tcReadStructEnd(r);
                break;
            }
            case 8: {
                ph.hasDataV2 = true;
                tcReadStructBegin(r);
                short sf; ubyte st;
                while (tcReadFieldBegin(r, &sf, &st)) {
                    switch (sf) {
                        case 1: ph.dataV2.numValues = tcReadI32(r); break;
                        case 2: ph.dataV2.numNulls = tcReadI32(r); break;
                        case 3: ph.dataV2.numRows = tcReadI32(r); break;
                        case 4: ph.dataV2.encoding = tcReadI32(r); break;
                        case 5: ph.dataV2.defLevelsByteLen = tcReadI32(r); break;
                        case 6: ph.dataV2.repLevelsByteLen = tcReadI32(r); break;
                        case 7: ph.dataV2.hasIsCompressed = true; ph.dataV2.isCompressed = tcReadBool(r); break;
                        case 8: decodeStatistics(r, &ph.dataV2.statistics); break;
                        default: tcSkipValue(r, st, 0); break;
                    }
                }
                tcReadStructEnd(r);
                break;
            }
            default: tcSkipValue(r, ft, 0); break;
        }
    }
    tcReadStructEnd(r);
}

// ---- OffsetIndex ----

void encodeOffsetIndex(TCompactWriter* w, const(OffsetIndex)* oi) {
    tcWriteStructBegin(w);
    tcWriteFieldHeader(w, 1, CT_LIST);
    tcWriteListBegin(w, CT_STRUCT, oi.numLocations);
    for (uint i = 0; i < oi.numLocations; i++) {
        tcWriteStructBegin(w);
        tcWriteI64Field(w, 1, oi.locations[i].offset);
        tcWriteI32Field(w, 2, oi.locations[i].compressedPageSize);
        tcWriteI64Field(w, 3, oi.locations[i].firstRowIndex);
        tcWriteStructEnd(w);
    }
    tcWriteStructEnd(w);
}

void decodeOffsetIndex(TCompactReader* r, OffsetIndex* oi) {
    memset(oi, 0, OffsetIndex.sizeof);
    tcReadStructBegin(r);
    short fid; ubyte ft;
    while (tcReadFieldBegin(r, &fid, &ft)) {
        if (fid == 1 && ft == CT_LIST) {
            ubyte et; uint sz;
            tcReadListBegin(r, &et, &sz);
            oi.numLocations = 0;
            for (uint i = 0; i < sz && !r.err; i++) {
                if (oi.numLocations < MAX_PAGE_LOCS) {
                    PageLocation* pl = &oi.locations[oi.numLocations++];
                    tcReadStructBegin(r);
                    short sf; ubyte st;
                    while (tcReadFieldBegin(r, &sf, &st)) {
                        switch (sf) {
                            case 1: pl.offset = tcReadI64(r); break;
                            case 2: pl.compressedPageSize = tcReadI32(r); break;
                            case 3: pl.firstRowIndex = tcReadI64(r); break;
                            default: tcSkipValue(r, st, 0); break;
                        }
                    }
                    tcReadStructEnd(r);
                } else {
                    tcSkipValue(r, CT_STRUCT, 0);
                }
            }
        } else {
            tcSkipValue(r, ft, 0);
        }
    }
    tcReadStructEnd(r);
}

// ---- Parquet File Footer Framing: "PAR1" + FileMetaData + u32LE(footerLen) + "PAR1" ----

uint writeParquetFooterFramed(ubyte* outBuf, uint cap, const(FileMetaData)* fm) {
    if (cap < 16) return 0;
    // Leading magic
    outBuf[0] = 'P'; outBuf[1] = 'A'; outBuf[2] = 'R'; outBuf[3] = '1';
    TCompactWriter w;
    tcWriterInit(&w, outBuf + 4, cap - 12);
    encodeFileMetaData(&w, fm);
    if (w.overflow) return 0;
    uint metaLen = w.pos;
    uint tail = 4 + metaLen;
    outBuf[tail + 0] = cast(ubyte)(metaLen & 0xffu);
    outBuf[tail + 1] = cast(ubyte)((metaLen >> 8) & 0xffu);
    outBuf[tail + 2] = cast(ubyte)((metaLen >> 16) & 0xffu);
    outBuf[tail + 3] = cast(ubyte)((metaLen >> 24) & 0xffu);
    outBuf[tail + 4] = 'P'; outBuf[tail + 5] = 'A'; outBuf[tail + 6] = 'R'; outBuf[tail + 7] = '1';
    return tail + 8;
}

bool readParquetFooterFramed(const(ubyte)* buf, uint totalLen, FileMetaData* outFm) {
    if (totalLen < 12) return false;
    if (buf[0] != 'P' || buf[1] != 'A' || buf[2] != 'R' || buf[3] != '1') return false;
    uint m = totalLen - 4;
    if (buf[m] != 'P' || buf[m + 1] != 'A' || buf[m + 2] != 'R' || buf[m + 3] != '1') return false;
    uint lp = totalLen - 8;
    uint metaLen = cast(uint)buf[lp] |
                   (cast(uint)buf[lp + 1] << 8) |
                   (cast(uint)buf[lp + 2] << 16) |
                   (cast(uint)buf[lp + 3] << 24);
    if (metaLen + 12 != totalLen) return false;
    TCompactReader r;
    tcReaderInit(&r, buf + 4, metaLen);
    decodeFileMetaData(&r, outFm);
    return !r.err && r.pos == metaLen;
}

// ---- Dremel Schema Tree Reconstructor (DFS flat list -> leaf paths, maxDef, maxRep) ----

private ulong fnvExtend(ulong h, const(ubyte)* data, uint len) {
    for (uint i = 0; i < len; i++) {
        h ^= cast(ulong)data[i];
        h *= 0x100000001b3UL;
    }
    return h;
}

private uint walkSchemaDfs(
    const(FileMetaData)* fm,
    uint idx,
    int curDef,
    int curRep,
    ulong curPathHash,
    LeafColumnDescriptor* leaves,
    uint* leafCount,
    uint maxLeaves
) {
    if (idx >= fm.numSchema) return idx;
    const(SchemaElement)* se = &fm.schema[idx];
    int nextDef = curDef;
    int nextRep = curRep;
    if (se.hasRepetition) {
        if (se.repetitionType == PQ_REP_OPTIONAL) nextDef++;
        else if (se.repetitionType == PQ_REP_REPEATED) {
            nextDef++;
            nextRep++;
        }
    }
    ulong nextHash = fnvExtend(curPathHash ^ 0x2eUL, &se.name.data[0], se.name.len);

    if (se.hasNumChildren && se.numChildren > 0) {
        uint cursor = idx + 1;
        for (int c = 0; c < se.numChildren && cursor < fm.numSchema; c++) {
            cursor = walkSchemaDfs(fm, cursor, nextDef, nextRep, nextHash, leaves, leafCount, maxLeaves);
        }
        return cursor;
    }

    if (*leafCount < maxLeaves) {
        LeafColumnDescriptor* ld = &leaves[*leafCount];
        ld.schemaIdx = idx;
        ld.physicalType = se.type;
        ld.maxDefLevel = nextDef;
        ld.maxRepLevel = nextRep;
        ld.pathHash = nextHash;
        (*leafCount)++;
    }
    return idx + 1;
}

uint reconstructDremelLeaves(const(FileMetaData)* fm, LeafColumnDescriptor* leaves, uint maxLeaves) {
    uint count = 0;
    if (fm.numSchema == 0) return 0;
    walkSchemaDfs(fm, 0, 0, 0, 0xcbf29ce484222325UL, leaves, &count, maxLeaves);
    return count;
}

// ---- Min-Max Statistics Predicate Pushdown Pruner ----
// Counts surviving row groups for predicate: low <= col[colIdx] <= high AND nullCount < numRows
uint pruneRowGroupsByInt64Range(const(FileMetaData)* fm, uint colIdx, long low, long high) {
    uint surviving = 0;
    for (uint g = 0; g < fm.numRowGroups; g++) {
        const(RowGroup)* rg = &fm.rowGroups[g];
        if (colIdx >= rg.numColumns) continue;
        const(ColumnChunk)* cc = &rg.columns[colIdx];
        if (!cc.hasMetaData || !cc.metaData.statistics.present) {
            surviving++;
            continue;
        }
        const(Statistics)* st = &cc.metaData.statistics;
        if (st.hasNullCount && st.nullCount >= rg.numRows) {
            continue; // All-null row group pruned!
        }
        if (st.hasMinValue && st.hasMaxValue && st.minValue.len == 8 && st.maxValue.len == 8) {
            long minV = getSmallI64LE(&st.minValue);
            long maxV = getSmallI64LE(&st.maxValue);
            if (maxV < low || minV > high) {
                continue; // Range disjoint -> row group pruned!
            }
        }
        surviving++;
    }
    return surviving;
}
