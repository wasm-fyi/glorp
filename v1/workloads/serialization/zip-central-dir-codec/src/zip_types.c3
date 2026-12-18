module zip_types;

// PKZIP APPNOTE signatures (little-endian)
const uint SIG_LFH        = 0x04034b50;
const uint SIG_DDESC      = 0x08074b50;
const uint SIG_CDFH       = 0x02014b50;
const uint SIG_ZIP64_EOCD = 0x06064b50;
const uint SIG_ZIP64_LOC  = 0x07064b50;
const uint SIG_EOCD       = 0x06054b50;

// Extra field header IDs
const ushort EXTRA_ZIP64         = 0x0001;
const ushort EXTRA_EXT_TIMESTAMP = 0x5455;

// Compression methods & flags
const ushort METHOD_STORE   = 0;
const ushort METHOD_DEFLATE = 8;
const ushort FLAG_DATA_DESC = 0x0008;
const ushort FLAG_UTF8      = 0x0800;

const ushort VERSION_NEEDED_DEFLATE = 20;
const ushort VERSION_NEEDED_ZIP64   = 45;
const ushort VERSION_MADE_BY_UNIX   = 0x031E;

const usz MAX_ENTRIES    = 64;
const usz MAX_NAME_LEN   = 128;
const usz MAX_COMMENT    = 96;
const usz MAX_ARCHIVE    = 262144;
const usz MAX_SCRATCH    = 32768;

// miniz + glorp_shim extern declarations
extern fn void glorp_heap_reset();
extern fn uint mz_crc32(uint crc, char* ptr, usz buf_len);
extern fn usz tdefl_compress_mem_to_mem(char* pOut_buf, usz out_buf_len, char* pSrc_buf, usz src_buf_len, int flags);
extern fn usz tinfl_decompress_mem_to_mem(char* pOut_buf, usz out_buf_len, char* pSrc_buf, usz src_buf_len, int flags);

const int TDEFL_DEFAULT_MAX_PROBES = 128;
const int TINFL_FLAG_USING_NON_WRAPPING_OUTPUT_BUF = 4;

struct DosDateTime {
    ushort dos_time;
    ushort dos_date;
}

struct ZipEntryInput {
    char[MAX_NAME_LEN] name;
    ushort name_len;
    char[MAX_COMMENT] comment;
    ushort comment_len;
    char* data;
    ulong data_len;
    uint mtime_unix;
    uint external_attr;
    ushort method_pref; // 0 = STORE, 8 = DEFLATE, 0xFFFF = AUTO
    bool use_data_desc;
    bool force_zip64;
}

struct ZipCdRecord {
    ushort version_made_by;
    ushort version_needed;
    ushort flags;
    ushort method;
    ushort mod_time;
    ushort mod_date;
    uint crc32;
    ulong comp_size;
    ulong uncomp_size;
    ulong local_hdr_offset;
    uint disk_number_start;
    ushort internal_attr;
    uint external_attr;
    uint mtime_unix;
    bool has_zip64_extra;
    bool has_ext_ts;
    char[MAX_NAME_LEN] name;
    ushort name_len;
    char[MAX_COMMENT] comment;
    ushort comment_len;
}

struct ZipArchiveSummary {
    ulong entry_count;
    ulong cd_offset;
    ulong cd_size;
    bool is_zip64;
    ulong zip64_eocd_offset;
    ushort comment_len;
    char[MAX_COMMENT] comment;
    ZipCdRecord[MAX_ENTRIES] entries;
}

fn DosDateTime pack_dos_datetime(uint year, uint month, uint day, uint hour, uint minute, uint second) {
    uint y = year < 1980 ? 0 : (year > 2107 ? 127 : year - 1980);
    uint m = month < 1 ? 1 : (month > 12 ? 12 : month);
    uint d = day < 1 ? 1 : (day > 31 ? 31 : day);
    uint hr = hour > 23 ? 23 : hour;
    uint mn = minute > 59 ? 59 : minute;
    uint sc = (second > 59 ? 59 : second) >> 1;

    DosDateTime res;
    res.dos_time = (ushort)((hr << 11) | (mn << 5) | sc);
    res.dos_date = (ushort)((y << 9) | (m << 5) | d);
    return res;
}

fn uint verify_dos_roundtrip(DosDateTime dt) {
    uint sec = (uint)(dt.dos_time & 0x1F) * 2;
    uint min = (uint)((dt.dos_time >> 5) & 0x3F);
    uint hr  = (uint)((dt.dos_time >> 11) & 0x1F);
    uint day = (uint)(dt.dos_date & 0x1F);
    uint mon = (uint)((dt.dos_date >> 5) & 0x0F);
    uint yr  = (uint)((dt.dos_date >> 9) & 0x7F) + 1980;
    return (yr * 10000 + mon * 100 + day) ^ ((hr * 3600 + min * 60 + sec) << 16);
}
