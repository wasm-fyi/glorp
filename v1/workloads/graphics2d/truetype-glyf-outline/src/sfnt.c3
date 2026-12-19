module sfnt;

const uint TAG_HEAD = 0x68656164; // 'head'
const uint TAG_HHEA = 0x68686561; // 'hhea'
const uint TAG_MAXP = 0x6D617870; // 'maxp'
const uint TAG_HMTX = 0x686D7478; // 'hmtx'
const uint TAG_LOCA = 0x6C6F6361; // 'loca'
const uint TAG_GLYF = 0x676C7966; // 'glyf'

struct TableSlice {
    uint offset;
    uint length;
    bool found;
}

struct SfntFont {
    char* data;
    uint size;
    ushort num_tables;

    TableSlice head;
    TableSlice hhea;
    TableSlice maxp;
    TableSlice hmtx;
    TableSlice loca;
    TableSlice glyf;

    ushort units_per_em;
    short bbox_xmin;
    short bbox_ymin;
    short bbox_xmax;
    short bbox_ymax;
    short index_to_loc_format;

    short ascent;
    short descent;
    short line_gap;
    ushort advance_width_max;
    ushort num_hmetrics;

    ushort num_glyphs;
}

struct HMetric {
    ushort advance_width;
    short lsb;
}

struct GlyphRange {
    uint offset;
    uint length;
    bool valid;
}

fn ushort read_u16(char* p, uint off) {
    return ((ushort)p[off] << 8) | (ushort)p[off + 1];
}

fn short read_i16(char* p, uint off) {
    return (short)read_u16(p, off);
}

fn uint read_u32(char* p, uint off) {
    return ((uint)p[off] << 24) |
           ((uint)p[off + 1] << 16) |
           ((uint)p[off + 2] << 8) |
           (uint)p[off + 3];
}

fn TableSlice find_table(char* data, uint size, ushort num_tables, uint target_tag) {
    TableSlice empty = { 0, 0, false };
    uint dir_base = 12;
    for (ushort i = 0; i < num_tables; i++) {
        uint rec = dir_base + (uint)i * 16;
        if (rec + 16 > size) return empty;
        uint tag = read_u32(data, rec);
        if (tag == target_tag) {
            uint off = read_u32(data, rec + 8);
            uint len = read_u32(data, rec + 12);
            if (off + len > size) return empty;
            TableSlice ts = { off, len, true };
            return ts;
        }
    }
    return empty;
}

fn bool verify_table_checksum(char* data, uint size, TableSlice ts, uint expected_csum, bool is_head) {
    if (!ts.found) return false;
    uint sum = 0;
    uint nlongs = (ts.length + 3) / 4;
    for (uint i = 0; i < nlongs; i++) {
        uint pos = ts.offset + i * 4;
        if (is_head && i == 2) {
            // head.checkSumAdjustment field is zeroed during checksum computation
            continue;
        }
        uint w = 0;
        for (uint b = 0; b < 4; b++) {
            uint byte_val = (pos + b < ts.offset + ts.length && pos + b < size) ? (uint)data[pos + b] : 0;
            w = (w << 8) | byte_val;
        }
        sum += w;
    }
    return sum == expected_csum;
}

fn bool parse_sfnt(char* data, uint size, SfntFont* out) {
    if (size < 12) return false;
    uint sfnt_ver = read_u32(data, 0);
    if (sfnt_ver != 0x00010000 && sfnt_ver != 0x74727565) return false;

    ushort num_tables = read_u16(data, 4);
    if (12 + (uint)num_tables * 16 > size) return false;

    out.data = data;
    out.size = size;
    out.num_tables = num_tables;

    out.head = find_table(data, size, num_tables, TAG_HEAD);
    out.hhea = find_table(data, size, num_tables, TAG_HHEA);
    out.maxp = find_table(data, size, num_tables, TAG_MAXP);
    out.hmtx = find_table(data, size, num_tables, TAG_HMTX);
    out.loca = find_table(data, size, num_tables, TAG_LOCA);
    out.glyf = find_table(data, size, num_tables, TAG_GLYF);

    if (!out.head.found || !out.hhea.found || !out.maxp.found ||
        !out.hmtx.found || !out.loca.found || !out.glyf.found) {
        return false;
    }

    // Verify table directory checksums
    for (ushort i = 0; i < num_tables; i++) {
        uint rec = 12 + (uint)i * 16;
        uint tag = read_u32(data, rec);
        uint csum = read_u32(data, rec + 4);
        uint off = read_u32(data, rec + 8);
        uint len = read_u32(data, rec + 12);
        TableSlice ts = { off, len, true };
        if (!verify_table_checksum(data, size, ts, csum, tag == TAG_HEAD)) {
            return false;
        }
    }

    // Decode 'head' (minimum 54 bytes)
    if (out.head.length < 54) return false;
    uint h_off = out.head.offset;
    uint magic = read_u32(data, h_off + 12);
    if (magic != 0x5F0F3CF5) return false;
    out.units_per_em = read_u16(data, h_off + 18);
    out.bbox_xmin = read_i16(data, h_off + 36);
    out.bbox_ymin = read_i16(data, h_off + 38);
    out.bbox_xmax = read_i16(data, h_off + 40);
    out.bbox_ymax = read_i16(data, h_off + 42);
    out.index_to_loc_format = read_i16(data, h_off + 50);
    if (out.index_to_loc_format != 0 && out.index_to_loc_format != 1) return false;

    // Decode 'hhea' (minimum 36 bytes)
    if (out.hhea.length < 36) return false;
    uint hh_off = out.hhea.offset;
    out.ascent = read_i16(data, hh_off + 4);
    out.descent = read_i16(data, hh_off + 6);
    out.line_gap = read_i16(data, hh_off + 8);
    out.advance_width_max = read_u16(data, hh_off + 10);
    out.num_hmetrics = read_u16(data, hh_off + 34);
    if (out.num_hmetrics == 0) return false;

    // Decode 'maxp' (minimum 6 bytes)
    if (out.maxp.length < 6) return false;
    out.num_glyphs = read_u16(data, out.maxp.offset + 4);
    if (out.num_glyphs == 0) return false;

    return true;
}

fn HMetric get_hmetric(SfntFont* font, ushort glyph_id) {
    HMetric m = { 0, 0 };
    if (glyph_id >= font.num_glyphs) return m;

    uint base = font.hmtx.offset;
    if (glyph_id < font.num_hmetrics) {
        uint pos = base + (uint)glyph_id * 4;
        if (pos + 4 <= base + font.hmtx.length) {
            m.advance_width = read_u16(font.data, pos);
            m.lsb = read_i16(font.data, pos + 2);
        }
    } else {
        uint last_aw_pos = base + (uint)(font.num_hmetrics - 1) * 4;
        if (last_aw_pos + 2 <= base + font.hmtx.length) {
            m.advance_width = read_u16(font.data, last_aw_pos);
        }
        uint lsb_idx = (uint)(glyph_id - font.num_hmetrics);
        uint lsb_pos = base + (uint)font.num_hmetrics * 4 + lsb_idx * 2;
        if (lsb_pos + 2 <= base + font.hmtx.length) {
            m.lsb = read_i16(font.data, lsb_pos);
        }
    }
    return m;
}

fn GlyphRange get_glyph_range(SfntFont* font, ushort glyph_id) {
    GlyphRange r = { 0, 0, false };
    if (glyph_id >= font.num_glyphs) return r;

    uint loc_off = font.loca.offset;
    uint off0 = 0;
    uint off1 = 0;

    if (font.index_to_loc_format == 0) {
        uint pos = loc_off + (uint)glyph_id * 2;
        if (pos + 4 > loc_off + font.loca.length) return r;
        off0 = (uint)read_u16(font.data, pos) * 2;
        off1 = (uint)read_u16(font.data, pos + 2) * 2;
    } else {
        uint pos = loc_off + (uint)glyph_id * 4;
        if (pos + 8 > loc_off + font.loca.length) return r;
        off0 = read_u32(font.data, pos);
        off1 = read_u32(font.data, pos + 4);
    }

    if (off1 < off0 || off1 > font.glyf.length) return r;
    r.offset = font.glyf.offset + off0;
    r.length = off1 - off0;
    r.valid = true;
    return r;
}
