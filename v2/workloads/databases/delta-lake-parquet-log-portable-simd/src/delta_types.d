module delta_types;

extern (C) @nogc nothrow {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void* glorp_realloc(void* ptr, size_t size);
    void glorp_free(void* ptr);
    void* memcpy(void* dst, const(void)* src, size_t n);
    void* memset(void* dst, int c, size_t n);

    int LZ4_compress_default(const(char)* src, char* dst, int srcSize, int dstCapacity);
    int LZ4_decompress_safe(const(char)* src, char* dst, int compressedSize, int dstCapacity);
    ulong XXH64(const(void)* input, size_t length, ulong seed);

    size_t delta_serialize_action_json(const(DeltaActionRaw)* act, char* out_buf, size_t out_cap);
    int delta_parse_action_json(const(char)* line, size_t len, DeltaActionRaw* outAct);
}

enum DeltaActionKind : uint {
    ACT_PROTOCOL = 1,
    ACT_METADATA = 2,
    ACT_ADD      = 3,
    ACT_REMOVE   = 4,
    ACT_TXN      = 5,
}

struct DeltaActionRaw {
    uint kind;
    uint min_reader;
    uint min_writer;
    ulong size_bytes;
    long mod_time;
    uint data_change;
    long num_records;
    long min_ts;
    long max_ts;
    long min_amount;
    long max_amount;
    long null_count;
    long txn_version;
    uint schema_version;
    char[64] path;
    char[16] region;
    char[16] dt;
    char[24] app_id;
}

struct CommitFile {
    ulong ver;
    char* ndjson;
    size_t ndjson_len;
    ulong xxh64;
}

struct ActiveFile {
    bool alive;
    ulong path_hash;
    ulong size_bytes;
    long mod_time;
    long num_records;
    long min_ts;
    long max_ts;
    long min_amount;
    long max_amount;
    long null_count;
    char[64] path;
    char[16] region;
    char[16] dt;
}

struct TxnEntry {
    char[24] app_id;
    long txn_version;
}

struct DeltaSnapshot {
    ulong ver;
    uint min_reader;
    uint min_writer;
    uint schema_version;
    ActiveFile* files;
    size_t file_count;
    size_t file_cap;
    TxnEntry[8] txns;
    size_t txn_count;
}

struct ByteBuf {
    ubyte* ptr;
    size_t len;
    size_t cap;

@nogc nothrow:
    void initCap(size_t initial) {
        size_t c = initial < 128 ? 128 : initial;
        ptr = cast(ubyte*) glorp_malloc(c);
        len = 0;
        cap = c;
    }

    void ensure(size_t extra) {
        if (len + extra <= cap) return;
        size_t nc = cap == 0 ? 256 : cap * 2;
        while (nc < len + extra) nc *= 2;
        ubyte* np = cast(ubyte*) glorp_malloc(nc);
        if (ptr !is null && len > 0) memcpy(np, ptr, len);
        if (ptr !is null) glorp_free(ptr);
        ptr = np;
        cap = nc;
    }

    void putBytes(const(ubyte)* src, size_t n) {
        ensure(n);
        memcpy(ptr + len, src, n);
        len += n;
    }

    void putU32(uint v) {
        ensure(4);
        memcpy(ptr + len, &v, 4);
        len += 4;
    }

    void putU64(ulong v) {
        ensure(8);
        memcpy(ptr + len, &v, 8);
        len += 8;
    }
}

@nogc nothrow:

ulong fnvMix(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

size_t cstrLen(const(char)* s, size_t maxN) {
    size_t i = 0;
    while (i < maxN && s[i] != '\0') i++;
    return i;
}

bool cstrEq(const(char)* a, const(char)* b, size_t maxN) {
    for (size_t i = 0; i < maxN; i++) {
        if (a[i] != b[i]) return false;
        if (a[i] == '\0') return true;
    }
    return true;
}

int cstrCmp(const(char)* a, const(char)* b, size_t maxN) {
    for (size_t i = 0; i < maxN; i++) {
        if (a[i] != b[i]) return cast(int)(cast(ubyte)a[i]) - cast(int)(cast(ubyte)b[i]);
        if (a[i] == '\0') return 0;
    }
    return 0;
}

void writeCstr(char* dst, size_t cap, const(char)[] src) {
    size_t n = src.length < cap - 1 ? src.length : cap - 1;
    for (size_t i = 0; i < n; i++) dst[i] = src[i];
    dst[n] = '\0';
}
