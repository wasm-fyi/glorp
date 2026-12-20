module vbi;
import mem;

const uint MAX_VBI = 268435455; // (1 << 28) - 1

struct BufWriter {
    char* data;
    usz pos;
    usz cap;
    bool err;
}

struct BufReader {
    char* data;
    usz pos;
    usz len;
    bool err;
}

struct Slice {
    char* ptr;
    usz len;
}

fn bool slice_eq(Slice a, Slice b) {
    if (a.len != b.len) return false;
    return mem::bytes_equal(a.ptr, b.ptr, a.len);
}

fn usz vbi_size(uint val) {
    if (val < 128) return 1;
    if (val < 16384) return 2;
    if (val < 2097152) return 3;
    return 4;
}

fn void write_u8(BufWriter* w, char b) {
    if (w.err || w.pos >= w.cap) { w.err = true; return; }
    w.data[w.pos++] = b;
}

fn void write_u16(BufWriter* w, ushort v) {
    write_u8(w, (char)(v >> 8));
    write_u8(w, (char)(v & 0xff));
}

fn void write_u32(BufWriter* w, uint v) {
    write_u8(w, (char)(v >> 24));
    write_u8(w, (char)((v >> 16) & 0xff));
    write_u8(w, (char)((v >> 8) & 0xff));
    write_u8(w, (char)(v & 0xff));
}

fn void write_vbi(BufWriter* w, uint val) {
    if (val > MAX_VBI) { w.err = true; return; }
    uint x = val;
    do {
        char enc = (char)(x & 0x7f);
        x >>= 7;
        if (x > 0) enc |= 0x80;
        write_u8(w, enc);
    } while (x > 0);
}

fn void write_bytes(BufWriter* w, char* src, usz len) {
    if (w.err || w.pos + len > w.cap) { w.err = true; return; }
    if (len > 0) mem::memcpy(&w.data[w.pos], src, len);
    w.pos += len;
}

fn void write_bin(BufWriter* w, Slice s) {
    if (s.len > 65535) { w.err = true; return; }
    write_u16(w, (ushort)s.len);
    write_bytes(w, s.ptr, s.len);
}

fn bool valid_mqtt_utf8(char* s, usz len) {
    usz i = 0;
    while (i < len) {
        uint b0 = (uint)(char)s[i];
        if (b0 == 0) return false; // MQTT-1.5.4-2: U+0000 forbidden
        if (b0 < 0x80) {
            i++;
        } else if ((b0 & 0xe0) == 0xc0) {
            if (i + 1 >= len) return false;
            uint b1 = (uint)(char)s[i + 1];
            if ((b1 & 0xc0) != 0x80) return false;
            uint cp = ((b0 & 0x1f) << 6) | (b1 & 0x3f);
            if (cp < 0x80) return false; // overlong
            i += 2;
        } else if ((b0 & 0xf0) == 0xe0) {
            if (i + 2 >= len) return false;
            uint b1 = (uint)(char)s[i + 1];
            uint b2 = (uint)(char)s[i + 2];
            if ((b1 & 0xc0) != 0x80 || (b2 & 0xc0) != 0x80) return false;
            uint cp = ((b0 & 0x0f) << 12) | ((b1 & 0x3f) << 6) | (b2 & 0x3f);
            if (cp < 0x800 || (cp >= 0xd800 && cp <= 0xdfff)) return false;
            i += 3;
        } else if ((b0 & 0xf8) == 0xf0) {
            if (i + 3 >= len) return false;
            uint b1 = (uint)(char)s[i + 1];
            uint b2 = (uint)(char)s[i + 2];
            uint b3 = (uint)(char)s[i + 3];
            if ((b1 & 0xc0) != 0x80 || (b2 & 0xc0) != 0x80 || (b3 & 0xc0) != 0x80) return false;
            uint cp = ((b0 & 0x07) << 18) | ((b1 & 0x3f) << 12) | ((b2 & 0x3f) << 6) | (b3 & 0x3f);
            if (cp < 0x10000 || cp > 0x10ffff) return false;
            i += 4;
        } else {
            return false;
        }
    }
    return true;
}

fn void write_utf8(BufWriter* w, Slice s) {
    if (!valid_mqtt_utf8(s.ptr, s.len)) { w.err = true; return; }
    write_bin(w, s);
}

// MQTT 5.0 Topic Name (must be non-empty valid UTF-8, no '+' or '#')
fn bool valid_topic_name(Slice s) {
    if (s.len == 0 || !valid_mqtt_utf8(s.ptr, s.len)) return false;
    for (usz i = 0; i < s.len; i++) {
        if (s.ptr[i] == '+' || s.ptr[i] == '#') return false;
    }
    return true;
}

// MQTT 5.0 Topic Filter wildcard validator (supports '+' single-level, '#' multi-level at end, $share/group/filter)
fn bool valid_topic_filter(Slice s) {
    if (s.len == 0 || !valid_mqtt_utf8(s.ptr, s.len)) return false;
    usz start = 0;
    // Check shared subscription prefix "$share/{ShareName}/{filter}"
    if (s.len >= 7 && s.ptr[0] == '$' && s.ptr[1] == 's' && s.ptr[2] == 'h' &&
        s.ptr[3] == 'a' && s.ptr[4] == 'r' && s.ptr[5] == 'e' && s.ptr[6] == '/') {
        usz slash = 7;
        while (slash < s.len && s.ptr[slash] != '/') {
            if (s.ptr[slash] == '+' || s.ptr[slash] == '#') return false;
            slash++;
        }
        if (slash == 7 || slash + 1 >= s.len) return false;
        start = slash + 1;
    }

    usz i = start;
    while (i < s.len) {
        usz seg_start = i;
        while (i < s.len && s.ptr[i] != '/') {
            i++;
        }
        usz seg_len = i - seg_start;
        for (usz k = seg_start; k < i; k++) {
            char c = s.ptr[k];
            if (c == '+' && seg_len != 1) return false;
            if (c == '#' && (seg_len != 1 || i != s.len)) return false;
        }
        if (i < s.len && s.ptr[i] == '/') i++;
    }
    return true;
}

fn char read_u8(BufReader* r) {
    if (r.err || r.pos >= r.len) { r.err = true; return 0; }
    return r.data[r.pos++];
}

fn ushort read_u16(BufReader* r) {
    uint hi = (uint)(char)read_u8(r);
    uint lo = (uint)(char)read_u8(r);
    return (ushort)((hi << 8) | lo);
}

fn uint read_u32(BufReader* r) {
    uint b0 = (uint)(char)read_u8(r);
    uint b1 = (uint)(char)read_u8(r);
    uint b2 = (uint)(char)read_u8(r);
    uint b3 = (uint)(char)read_u8(r);
    return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3;
}

fn uint read_vbi(BufReader* r) {
    uint mult = 1;
    uint val = 0;
    uint count = 0;
    while (true) {
        char enc = read_u8(r);
        if (r.err) return 0;
        // Reject non-canonical trailing 0x00 when count > 0
        if (count > 0 && enc == 0) { r.err = true; return 0; }
        val += (uint)(enc & 0x7f) * mult;
        if ((enc & 0x80) == 0) break;
        count++;
        if (count >= 4) { r.err = true; return 0; }
        mult *= 128;
    }
    return val;
}

fn Slice read_bin(BufReader* r) {
    ushort n = read_u16(r);
    if (r.err || r.pos + (usz)n > r.len) {
        r.err = true;
        return (Slice) { null, 0 };
    }
    char* copy = mem::arena_copy(&r.data[r.pos], (usz)n);
    if (copy == null) { r.err = true; return (Slice) { null, 0 }; }
    r.pos += (usz)n;
    return (Slice) { copy, (usz)n };
}

fn Slice read_utf8(BufReader* r) {
    Slice s = read_bin(r);
    if (r.err) return s;
    if (!valid_mqtt_utf8(s.ptr, s.len)) {
        r.err = true;
        return (Slice) { null, 0 };
    }
    return s;
}
