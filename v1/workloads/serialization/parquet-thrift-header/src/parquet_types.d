module parquet_types;

extern(C) @nogc nothrow:

// Official Apache Parquet Format (parquet.thrift) Enums & Fixed-Arena Structs

enum int PQ_TYPE_BOOLEAN              = 0;
enum int PQ_TYPE_INT32                = 1;
enum int PQ_TYPE_INT64                = 2;
enum int PQ_TYPE_INT96                = 3;
enum int PQ_TYPE_FLOAT                = 4;
enum int PQ_TYPE_DOUBLE               = 5;
enum int PQ_TYPE_BYTE_ARRAY           = 6;
enum int PQ_TYPE_FIXED_LEN_BYTE_ARRAY = 7;

enum int PQ_CONV_NONE             = -1;
enum int PQ_CONV_UTF8             = 0;
enum int PQ_CONV_MAP              = 1;
enum int PQ_CONV_LIST             = 3;
enum int PQ_CONV_DECIMAL          = 5;
enum int PQ_CONV_DATE             = 6;
enum int PQ_CONV_TIMESTAMP_MILLIS = 9;
enum int PQ_CONV_INT_32           = 17;
enum int PQ_CONV_JSON             = 20;

enum int PQ_REP_REQUIRED = 0;
enum int PQ_REP_OPTIONAL = 1;
enum int PQ_REP_REPEATED = 2;

enum int PQ_ENC_PLAIN               = 0;
enum int PQ_ENC_PLAIN_DICTIONARY    = 2;
enum int PQ_ENC_RLE                 = 3;
enum int PQ_ENC_BIT_PACKED          = 4;
enum int PQ_ENC_DELTA_BINARY_PACKED = 5;
enum int PQ_ENC_DELTA_BYTE_ARRAY    = 7;
enum int PQ_ENC_RLE_DICTIONARY      = 8;

enum int PQ_CODEC_UNCOMPRESSED = 0;
enum int PQ_CODEC_SNAPPY       = 1;
enum int PQ_CODEC_GZIP         = 2;
enum int PQ_CODEC_BROTLI       = 4;
enum int PQ_CODEC_LZ4          = 5;
enum int PQ_CODEC_ZSTD         = 6;

enum int PQ_PAGE_DATA_PAGE       = 0;
enum int PQ_PAGE_INDEX_PAGE      = 1;
enum int PQ_PAGE_DICTIONARY_PAGE = 2;
enum int PQ_PAGE_DATA_PAGE_V2    = 3;

enum int MAX_SCHEMA_ELEMS = 32;
enum int MAX_ROW_GROUPS   = 6;
enum int MAX_COLS_PER_RG  = 16;
enum int MAX_KV_PAIRS     = 8;
enum int MAX_ENCODINGS    = 6;
enum int MAX_PATH_DEPTH   = 4;
enum int MAX_SORT_COLS    = 4;
enum int MAX_PAGE_LOCS    = 16;

struct SmallBytes {
    ubyte[32] data;
    uint len;
}

void setSmallStr(SmallBytes* s, const(char)* cstr) {
    uint i = 0;
    while (cstr[i] != 0 && i < 32) {
        s.data[i] = cast(ubyte)cstr[i];
        i++;
    }
    s.len = i;
}

void setSmallI64LE(SmallBytes* s, long v) {
    ulong u = cast(ulong)v;
    for (uint i = 0; i < 8; i++) {
        s.data[i] = cast(ubyte)((u >> (i * 8)) & 0xffUL);
    }
    s.len = 8;
}

long getSmallI64LE(const(SmallBytes)* s) {
    ulong u = 0;
    uint n = s.len < 8 ? s.len : 8;
    for (uint i = 0; i < n; i++) {
        u |= (cast(ulong)s.data[i]) << (i * 8);
    }
    return cast(long)u;
}

struct SchemaElement {
    bool hasType;
    int type;               // field 1
    bool hasTypeLength;
    int typeLength;         // field 2
    bool hasRepetition;
    int repetitionType;     // field 3
    SmallBytes name;        // field 4
    bool hasNumChildren;
    int numChildren;        // field 5
    bool hasConvertedType;
    int convertedType;      // field 6
    bool hasScale;
    int scale;              // field 7
    bool hasPrecision;
    int precision;          // field 8
    bool hasFieldId;
    int fieldId;            // field 9
}

struct Statistics {
    bool present;
    bool hasNullCount;
    long nullCount;         // field 3
    bool hasDistinctCount;
    long distinctCount;     // field 4
    bool hasMaxValue;
    SmallBytes maxValue;    // field 5
    bool hasMinValue;
    SmallBytes minValue;    // field 6
}

struct PageEncodingStats {
    int pageType;           // field 1
    int encoding;           // field 2
    int count;              // field 3
}

struct KeyValue {
    SmallBytes key;         // field 1
    bool hasValue;
    SmallBytes value;       // field 2
}

struct ColumnMetaData {
    int type;                                   // field 1
    int[MAX_ENCODINGS] encodings;               // field 2
    uint numEncodings;
    SmallBytes[MAX_PATH_DEPTH] pathInSchema;    // field 3
    uint pathLen;
    int codec;                                  // field 4
    long numValues;                             // field 5
    long totalUncompressedSize;                 // field 6
    long totalCompressedSize;                   // field 7
    long dataPageOffset;                        // field 9
    bool hasIndexPageOffset;
    long indexPageOffset;                       // field 10
    bool hasDictPageOffset;
    long dictionaryPageOffset;                  // field 11
    Statistics statistics;                      // field 12
    PageEncodingStats[4] encodingStats;         // field 13
    uint numEncodingStats;
    bool hasBloomFilterOffset;
    long bloomFilterOffset;                     // field 14
}

struct ColumnChunk {
    bool hasFilePath;
    SmallBytes filePath;        // field 1
    long fileOffset;            // field 2
    bool hasMetaData;
    ColumnMetaData metaData;    // field 3
    bool hasOffsetIndex;
    long offsetIndexOffset;     // field 4
    int offsetIndexLength;      // field 5
    bool hasColumnIndex;
    long columnIndexOffset;     // field 6
    int columnIndexLength;      // field 7
}

struct SortingColumn {
    int columnIdx;              // field 1
    bool descending;            // field 2
    bool nullsFirst;            // field 3
}

struct RowGroup {
    ColumnChunk[MAX_COLS_PER_RG] columns;       // field 1
    uint numColumns;
    long totalByteSize;                         // field 2
    long numRows;                               // field 3
    SortingColumn[MAX_SORT_COLS] sortingCols;   // field 4
    uint numSortingCols;
    bool hasFileOffset;
    long fileOffset;                            // field 5
    bool hasTotalCompressedSize;
    long totalCompressedSize;                   // field 6
    bool hasOrdinal;
    short ordinal;                              // field 7
}

struct FileMetaData {
    int versionNum;                             // field 1
    SchemaElement[MAX_SCHEMA_ELEMS] schema;     // field 2
    uint numSchema;
    long numRows;                               // field 3
    RowGroup[MAX_ROW_GROUPS] rowGroups;         // field 4
    uint numRowGroups;
    KeyValue[MAX_KV_PAIRS] kvMeta;              // field 5
    uint numKvMeta;
    bool hasCreatedBy;
    SmallBytes createdBy;                       // field 6
}

// ---- Parquet Page Headers ----

struct DataPageHeader {
    int numValues;                  // field 1
    int encoding;                   // field 2
    int defLevelEncoding;           // field 3
    int repLevelEncoding;           // field 4
    Statistics statistics;          // field 5
}

struct DictionaryPageHeader {
    int numValues;                  // field 1
    int encoding;                   // field 2
    bool hasIsSorted;
    bool isSorted;                  // field 3
}

struct DataPageHeaderV2 {
    int numValues;                  // field 1
    int numNulls;                   // field 2
    int numRows;                    // field 3
    int encoding;                   // field 4
    int defLevelsByteLen;           // field 5
    int repLevelsByteLen;           // field 6
    bool hasIsCompressed;
    bool isCompressed;              // field 7
    Statistics statistics;          // field 8
}

struct PageHeader {
    int type;                       // field 1
    int uncompressedPageSize;       // field 2
    int compressedPageSize;         // field 3
    bool hasCrc;
    int crc;                        // field 4
    bool hasDataV1;
    DataPageHeader dataV1;          // field 5
    bool hasDict;
    DictionaryPageHeader dict;      // field 7
    bool hasDataV2;
    DataPageHeaderV2 dataV2;        // field 8
}

// ---- Parquet Page Index (OffsetIndex) ----

struct PageLocation {
    long offset;                    // field 1
    int compressedPageSize;         // field 2
    long firstRowIndex;             // field 3
}

struct OffsetIndex {
    PageLocation[MAX_PAGE_LOCS] locations;  // field 1
    uint numLocations;
}

// Dremel leaf schema descriptor reconstructed from FileMetaData.schema
struct LeafColumnDescriptor {
    uint schemaIdx;
    int physicalType;
    int maxDefLevel;
    int maxRepLevel;
    ulong pathHash;
}
