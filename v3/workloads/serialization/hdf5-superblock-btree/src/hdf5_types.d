module hdf5_types;

extern(C) {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void glorp_free(void* ptr);
    void* memcpy(void* dst, const(void)* src, size_t n);
    void* memset(void* dst, int c, size_t n);

    int LZ4_compress_default(const(char)* src, char* dst, int srcSize, int dstCapacity);
    int LZ4_decompress_safe(const(char)* src, char* dst, int compressedSize, int dstCapacity);
    ulong XXH64(const(void)* input, size_t length, ulong seed);

    void hdf5_mem_reset();
    void hdf5_cache_write(ulong cache_off, const(void)* src_ptr, ulong len);
    void hdf5_cache_read(void* dst_ptr, ulong cache_off, ulong len);
    uint hdf5_cache_fletcher32(ulong cache_off, ulong len);
    ulong hdf5_cache_hash64(ulong cache_off, ulong len);
}

enum ulong H5_UNDEF64 = 0xFFFFFFFFFFFFFFFFUL;

// HDF5 File Format Signatures
static immutable ubyte[8] H5_SIG = [0x89, 'H', 'D', 'F', 0x0d, 0x0a, 0x1a, 0x0a];
static immutable ubyte[4] SIG_OHDR = ['O', 'H', 'D', 'R'];
static immutable ubyte[4] SIG_BTHD = ['B', 'T', 'H', 'D'];
static immutable ubyte[4] SIG_BTIN = ['B', 'T', 'I', 'N'];
static immutable ubyte[4] SIG_BTLF = ['B', 'T', 'L', 'F'];
static immutable ubyte[4] SIG_FRHP = ['F', 'R', 'H', 'P'];
static immutable ubyte[4] SIG_FHDB = ['F', 'H', 'D', 'B'];

// Object Header Message Types (HDF5 Spec IV.A.2)
enum ushort H5O_MSG_DATASPACE  = 0x0001;
enum ushort H5O_MSG_LINK_INFO  = 0x0002;
enum ushort H5O_MSG_DATATYPE   = 0x0003;
enum ushort H5O_MSG_LINK       = 0x0006;
enum ushort H5O_MSG_LAYOUT     = 0x0008;
enum ushort H5O_MSG_FILTER     = 0x000B;
enum ushort H5O_MSG_ATTRIBUTE  = 0x000C;

// Registered HDF5 Filters
enum ushort H5Z_FILTER_FLETCHER32 = 3;
enum ushort H5Z_FILTER_LZ4        = 32004;

// B-tree v2 Type 11: Chunked Raw Data with Filters
enum ubyte H5_BT2_CHUNK_FILTERED = 11;

pragma(inline, true)
uint readU16LE(const(ubyte)* p) {
    return cast(uint)p[0] | (cast(uint)p[1] << 8);
}

pragma(inline, true)
uint readU32LE(const(ubyte)* p) {
    return cast(uint)p[0]
        | (cast(uint)p[1] << 8)
        | (cast(uint)p[2] << 16)
        | (cast(uint)p[3] << 24);
}

pragma(inline, true)
ulong readU64LE(const(ubyte)* p) {
    return cast(ulong)readU32LE(p) | (cast(ulong)readU32LE(p + 4) << 32);
}

pragma(inline, true)
void writeU16LE(ubyte* p, ushort v) {
    p[0] = cast(ubyte)(v & 0xFFu);
    p[1] = cast(ubyte)((v >> 8) & 0xFFu);
}

pragma(inline, true)
void writeU32LE(ubyte* p, uint v) {
    p[0] = cast(ubyte)(v & 0xFFu);
    p[1] = cast(ubyte)((v >> 8) & 0xFFu);
    p[2] = cast(ubyte)((v >> 16) & 0xFFu);
    p[3] = cast(ubyte)((v >> 24) & 0xFFu);
}

pragma(inline, true)
void writeU64LE(ubyte* p, ulong v) {
    writeU32LE(p, cast(uint)(v & 0xFFFFFFFFUL));
    writeU32LE(p + 4, cast(uint)(v >> 32));
}

pragma(inline, true)
uint rotl32(uint x, uint k) {
    return (x << k) | (x >> (32 - k));
}

// Bob Jenkins lookup3 hash used by HDF5 v2 metadata checksums (Superblock v2, OHDR, BTHD/BTIN/BTLF, FRHP/FHDB)
uint hdf5Lookup3(const(ubyte)* data, size_t len, uint initval = 0) {
    uint a = 0xdeadbeefu + cast(uint)len + initval;
    uint b = a;
    uint c = a;

    size_t pos = 0;
    while (len > 12) {
        a += readU32LE(data + pos + 0);
        b += readU32LE(data + pos + 4);
        c += readU32LE(data + pos + 8);

        a -= c; a ^= rotl32(c, 4);  c += b;
        b -= a; b ^= rotl32(a, 6);  a += c;
        c -= b; c ^= rotl32(b, 8);  b += a;
        a -= c; a ^= rotl32(c, 16); c += b;
        b -= a; b ^= rotl32(a, 19); a += c;
        c -= b; c ^= rotl32(b, 4);  b += a;

        len -= 12;
        pos += 12;
    }

    switch (len) {
        case 12: c += readU32LE(data + pos + 8); b += readU32LE(data + pos + 4); a += readU32LE(data + pos + 0); break;
        case 11: c += cast(uint)data[pos + 10] << 16; goto case 10;
        case 10: c += cast(uint)data[pos + 9] << 8; goto case 9;
        case 9:  c += cast(uint)data[pos + 8]; goto case 8;
        case 8:  b += readU32LE(data + pos + 4); a += readU32LE(data + pos + 0); break;
        case 7:  b += cast(uint)data[pos + 6] << 16; goto case 6;
        case 6:  b += cast(uint)data[pos + 5] << 8; goto case 5;
        case 5:  b += cast(uint)data[pos + 4]; goto case 4;
        case 4:  a += readU32LE(data + pos + 0); break;
        case 3:  a += cast(uint)data[pos + 2] << 16; goto case 2;
        case 2:  a += cast(uint)data[pos + 1] << 8; goto case 1;
        case 1:  a += cast(uint)data[pos + 0]; break;
        default: return c;
    }

    c ^= b; c -= rotl32(b, 14);
    a ^= c; a -= rotl32(c, 11);
    b ^= a; b -= rotl32(a, 25);
    c ^= b; c -= rotl32(b, 16);
    a ^= c; a -= rotl32(c, 4);
    b ^= a; b -= rotl32(a, 14);
    c ^= b; c -= rotl32(b, 24);
    return c;
}

struct H5Buffer {
    ubyte* data;
    ulong cap;
    ulong len;

    void init(ubyte* buf, ulong capacity) {
        data = buf;
        cap = capacity;
        len = 0;
    }

    ulong allocBlock(ulong bytes, ulong alignBytes = 8) {
        ulong mask = alignBytes - 1;
        ulong aligned = (len + mask) & ~mask;
        if (aligned + bytes > cap) return H5_UNDEF64;
        if (aligned > len) {
            memset(data + len, 0, aligned - len);
        }
        memset(data + aligned, 0, bytes);
        len = aligned + bytes;
        return aligned;
    }

    bool writeBytes(ulong off, const(void)* src, ulong n) {
        if (off + n > cap) return false;
        memcpy(data + off, src, n);
        if (off + n > len) len = off + n;
        return true;
    }
}

struct H5SuperblockV2 {
    ubyte version_;
    ubyte size_of_offsets;
    ubyte size_of_lengths;
    ubyte consistency_flags;
    ulong base_addr;
    ulong sb_ext_addr;
    ulong eof_addr;
    ulong root_ohdr_addr;
    uint checksum;
}
