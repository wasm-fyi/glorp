module field_table;

import wire_primitives;

extern(C) @nogc nothrow:

struct FieldTableStats {
    uint entries;
    uint nested_tables;
    uint arrays;
    uint total_bytes;
    ulong digest;
}

struct WireWriter {
    ubyte* buf;
    size_t cap;
    size_t pos;
    bool overflow;

    @nogc nothrow:
    void put_u8(ubyte v) {
        if (pos + 1 > cap) { overflow = true; return; }
        buf[pos++] = v;
    }

    void put_u16(ushort v) {
        if (pos + 2 > cap) { overflow = true; return; }
        write_u16_be(buf + pos, v);
        pos += 2;
    }

    void put_u32(uint v) {
        if (pos + 4 > cap) { overflow = true; return; }
        write_u32_be(buf + pos, v);
        pos += 4;
    }

    void put_u64(ulong v) {
        if (pos + 8 > cap) { overflow = true; return; }
        write_u64_be(buf + pos, v);
        pos += 8;
    }

    void put_bytes(const(ubyte)* p, size_t n) {
        if (pos + n > cap) { overflow = true; return; }
        memcpy(buf + pos, p, n);
        pos += n;
    }

    void put_cstr_short(const(char)* s) {
        size_t n = 0;
        while (s[n] != 0 && n < 255) n++;
        put_u8(cast(ubyte)n);
        put_bytes(cast(const(ubyte)*)s, n);
    }

    void put_cstr_long(const(char)* s) {
        uint n = 0;
        while (s[n] != 0) n++;
        put_u32(n);
        put_bytes(cast(const(ubyte)*)s, n);
    }
}

void ft_put_kv_short_longstr(WireWriter* w, const(char)* key, const(char)* val) {
    w.put_cstr_short(key);
    w.put_u8('S');
    w.put_cstr_long(val);
}

void ft_put_kv_i32(WireWriter* w, const(char)* key, int val) {
    w.put_cstr_short(key);
    w.put_u8('I');
    w.put_u32(cast(uint)val);
}

void ft_put_kv_u64(WireWriter* w, const(char)* key, ulong val) {
    w.put_cstr_short(key);
    w.put_u8('l');
    w.put_u64(val);
}

void ft_put_kv_bool(WireWriter* w, const(char)* key, bool val) {
    w.put_cstr_short(key);
    w.put_u8('t');
    w.put_u8(val ? 1 : 0);
}

private bool ft_decode_value(const(ubyte)* data, size_t len, ref size_t pos, int depth, FieldTableStats* stats);

bool ft_decode_table(const(ubyte)* data, size_t len, ref size_t pos, int depth, FieldTableStats* stats) {
    if (depth > 8 || pos + 4 > len) return false;
    uint table_len = read_u32_be(data + pos);
    pos += 4;
    if (pos + table_len > len) return false;
    size_t end_pos = pos + table_len;
    stats.total_bytes += table_len;

    while (pos < end_pos) {
        if (pos + 1 > end_pos) return false;
        ubyte klen = data[pos++];
        if (pos + klen > end_pos) return false;
        stats.digest = fnv1a64_bytes(stats.digest, data + pos, klen);
        pos += klen;

        if (!ft_decode_value(data, end_pos, pos, depth + 1, stats)) {
            return false;
        }
        stats.entries++;
    }
    return pos == end_pos;
}

private bool ft_decode_value(const(ubyte)* data, size_t len, ref size_t pos, int depth, FieldTableStats* stats) {
    if (depth > 8 || pos + 1 > len) return false;
    ubyte tag = data[pos++];
    stats.digest = fnv1a64_u64(stats.digest, tag);

    switch (tag) {
        case 't':
        case 'b':
        case 'B':
            if (pos + 1 > len) return false;
            stats.digest = fnv1a64_u64(stats.digest, data[pos]);
            pos += 1;
            return true;
        case 'U':
        case 'u':
            if (pos + 2 > len) return false;
            stats.digest = fnv1a64_u64(stats.digest, read_u16_be(data + pos));
            pos += 2;
            return true;
        case 'I':
        case 'i':
        case 'f':
            if (pos + 4 > len) return false;
            stats.digest = fnv1a64_u64(stats.digest, read_u32_be(data + pos));
            pos += 4;
            return true;
        case 'D':
            if (pos + 5 > len) return false;
            stats.digest = fnv1a64_bytes(stats.digest, data + pos, 5);
            pos += 5;
            return true;
        case 'L':
        case 'l':
        case 'd':
        case 'T':
            if (pos + 8 > len) return false;
            stats.digest = fnv1a64_u64(stats.digest, read_u64_be(data + pos));
            pos += 8;
            return true;
        case 's':
            if (pos + 1 > len) return false;
            {
                ubyte slen = data[pos++];
                if (pos + slen > len) return false;
                stats.digest = fnv1a64_bytes(stats.digest, data + pos, slen);
                pos += slen;
            }
            return true;
        case 'S':
            if (pos + 4 > len) return false;
            {
                uint slen = read_u32_be(data + pos);
                pos += 4;
                if (pos + slen > len) return false;
                stats.digest = fnv1a64_bytes(stats.digest, data + pos, slen);
                pos += slen;
            }
            return true;
        case 'F':
            stats.nested_tables++;
            return ft_decode_table(data, len, pos, depth + 1, stats);
        case 'A':
            if (pos + 4 > len) return false;
            {
                uint arr_len = read_u32_be(data + pos);
                pos += 4;
                if (pos + arr_len > len) return false;
                size_t arr_end = pos + arr_len;
                stats.arrays++;
                while (pos < arr_end) {
                    if (!ft_decode_value(data, arr_end, pos, depth + 1, stats)) return false;
                }
                return pos == arr_end;
            }
        case 'V':
            return true;
        default:
            return false;
    }
}
