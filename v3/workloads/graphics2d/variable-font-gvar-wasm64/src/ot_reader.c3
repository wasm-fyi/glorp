module ot_reader;

alias Float4 = float[<4>];
alias Int4 = int[<4>];

const uint TAG_HEAD = 0x68656164; // 'head'
const uint TAG_HHEA = 0x68686561; // 'hhea'
const uint TAG_HMTX = 0x686d7478; // 'hmtx'
const uint TAG_MAXP = 0x6d617870; // 'maxp'
const uint TAG_LOCA = 0x6c6f6361; // 'loca'
const uint TAG_GLYF = 0x676c7966; // 'glyf'
const uint TAG_FVAR = 0x66766172; // 'fvar'
const uint TAG_AVAR = 0x61766172; // 'avar'
const uint TAG_GVAR = 0x67766172; // 'gvar'

struct ByteSpan {
    char* ptr;
    uint len;
}

struct SfntTable {
    uint tag;
    uint offset;
    uint length;
}

fn char read_u8(char* p, uint off) @inline {
    return (char)p[off];
}

fn ichar read_i8(char* p, uint off) @inline {
    return (ichar)p[off];
}

fn ushort read_u16(char* p, uint off) @inline {
    return ((ushort)(char)p[off] << 8) | (ushort)(char)p[off + 1];
}

fn short read_i16(char* p, uint off) @inline {
    return (short)read_u16(p, off);
}

fn uint read_u32(char* p, uint off) @inline {
    return ((uint)(char)p[off] << 24)
         | ((uint)(char)p[off + 1] << 16)
         | ((uint)(char)p[off + 2] << 8)
         | (uint)(char)p[off + 3];
}

fn int read_i32(char* p, uint off) @inline {
    return (int)read_u32(p, off);
}

fn float read_fixed(char* p, uint off) @inline {
    return (float)read_i32(p, off) / 65536.0f;
}

fn float read_f2dot14(char* p, uint off) @inline {
    return (float)read_i16(p, off) / 16384.0f;
}

fn float abs_f32(float x) @inline {
    return x < 0.0f ? -x : x;
}

fn int round_i32(float x) @inline {
    return x >= 0.0f ? (int)(x + 0.5f) : (int)(x - 0.5f);
}

fn float clamp_f32(float x, float lo, float hi) @inline {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

fn bool find_sfnt_table(char* font_data, uint font_len, uint tag, ByteSpan* out_span) {
    if (font_len < 12) return false;
    ushort num_tables = read_u16(font_data, 4);
    if (12 + (uint)num_tables * 16 > font_len) return false;
    for (ushort i = 0; i < num_tables; i++) {
        uint rec_off = 12 + (uint)i * 16;
        uint t = read_u32(font_data, rec_off);
        if (t == tag) {
            uint off = read_u32(font_data, rec_off + 8);
            uint len = read_u32(font_data, rec_off + 12);
            if (off + len > font_len) return false;
            out_span.ptr = font_data + off;
            out_span.len = len;
            return true;
        }
    }
    return false;
}

// Big-endian writer helpers for building valid SFNT tables in corpus
struct BinWriter {
    char* buf;
    uint cap;
    uint pos;
}

fn void bw_init(BinWriter* w, char* buf, uint cap) {
    w.buf = buf;
    w.cap = cap;
    w.pos = 0;
}

fn void bw_u8(BinWriter* w, char v) {
    if (w.pos < w.cap) w.buf[w.pos++] = (char)v;
}

fn void bw_i8(BinWriter* w, ichar v) {
    bw_u8(w, (char)v);
}

fn void bw_u16(BinWriter* w, ushort v) {
    bw_u8(w, (char)(v >> 8));
    bw_u8(w, (char)(v & 0xFF));
}

fn void bw_i16(BinWriter* w, short v) {
    bw_u16(w, (ushort)v);
}

fn void bw_u32(BinWriter* w, uint v) {
    bw_u8(w, (char)(v >> 24));
    bw_u8(w, (char)((v >> 16) & 0xFF));
    bw_u8(w, (char)((v >> 8) & 0xFF));
    bw_u8(w, (char)(v & 0xFF));
}

fn void bw_i32(BinWriter* w, int v) {
    bw_u32(w, (uint)v);
}

fn void bw_fixed(BinWriter* w, float v) {
    bw_i32(w, round_i32(v * 65536.0f));
}

fn void bw_f2dot14(BinWriter* w, float v) {
    bw_i16(w, (short)round_i32(v * 16384.0f));
}

fn void bw_patch_u16(BinWriter* w, uint pos, ushort v) {
    w.buf[pos] = (char)(v >> 8);
    w.buf[pos + 1] = (char)(v & 0xFF);
}

fn void bw_patch_u32(BinWriter* w, uint pos, uint v) {
    w.buf[pos] = (char)(v >> 24);
    w.buf[pos + 1] = (char)((v >> 16) & 0xFF);
    w.buf[pos + 2] = (char)((v >> 8) & 0xFF);
    w.buf[pos + 3] = (char)(v & 0xFF);
}

fn void bw_align4(BinWriter* w) {
    while ((w.pos & 3) != 0) bw_u8(w, 0);
}
