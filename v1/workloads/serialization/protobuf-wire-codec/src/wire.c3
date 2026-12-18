module wire;
import mem;

const uint WIRE_VARINT = 0;
const uint WIRE_I64    = 1;
const uint WIRE_LEN    = 2;
const uint WIRE_SGROUP = 3;
const uint WIRE_EGROUP = 4;
const uint WIRE_I32    = 5;

const uint MAX_FIELD_NUM = 536870911;
const uint RESERVED_MIN  = 19000;
const uint RESERVED_MAX  = 19999;
const uint MAX_DEPTH     = 64;

struct WireWriter {
    char* buf;
    usz cap;
    usz pos;
    bool overflow;
}

struct WireReader {
    char* buf;
    usz len;
    usz pos;
    bool err;
}

fn void writer_init(WireWriter* w, char* buf, usz cap) {
    w.buf = buf;
    w.cap = cap;
    w.pos = 0;
    w.overflow = false;
}

fn void reader_init(WireReader* r, char* buf, usz len) {
    r.buf = buf;
    r.len = len;
    r.pos = 0;
    r.err = false;
}

fn uint zigzag32_encode(int v) {
    return ((uint)v << 1) ^ (uint)(v >> 31);
}

fn int zigzag32_decode(uint u) {
    return (int)((u >> 1) ^ (uint)(-(int)(u & 1)));
}

fn ulong zigzag64_encode(long v) {
    return ((ulong)v << 1) ^ (ulong)(v >> 63);
}

fn long zigzag64_decode(ulong u) {
    return (long)((u >> 1) ^ (ulong)(-(long)(u & 1)));
}

fn usz varint64_size(ulong v) {
    usz n = 1;
    while (v >= 0x80) {
        v >>= 7;
        n++;
    }
    return n;
}

fn usz varint32_signed_size(int v) {
    return varint64_size((ulong)(long)v);
}

fn usz tag_size(uint field_num) {
    return varint64_size((ulong)(field_num << 3));
}

fn bool valid_field_num(uint field_num) {
    if (field_num == 0 || field_num > MAX_FIELD_NUM) return false;
    if (field_num >= RESERVED_MIN && field_num <= RESERVED_MAX) return false;
    return true;
}

fn void write_byte(WireWriter* w, char b) {
    if (w.pos >= w.cap) {
        w.overflow = true;
        return;
    }
    w.buf[w.pos++] = b;
}

fn void write_bytes(WireWriter* w, char* data, usz len) {
    if (w.pos + len > w.cap) {
        w.overflow = true;
        return;
    }
    if (len > 0) {
        mem::memcpy(&w.buf[w.pos], data, len);
        w.pos += len;
    }
}

fn void write_varint64(WireWriter* w, ulong v) {
    while (v >= 0x80) {
        write_byte(w, (char)((v & 0x7f) | 0x80));
        v >>= 7;
    }
    write_byte(w, (char)v);
}

fn void write_varint32_signed(WireWriter* w, int v) {
    // Per Protobuf spec, negative int32 is sign-extended to 64 bits (10-byte varint).
    write_varint64(w, (ulong)(long)v);
}

fn void write_tag(WireWriter* w, uint field_num, uint wire_type) {
    write_varint64(w, ((ulong)field_num << 3) | (ulong)(wire_type & 7));
}

fn void write_fixed32(WireWriter* w, uint v) {
    if (w.pos + 4 > w.cap) {
        w.overflow = true;
        return;
    }
    w.buf[w.pos]     = (char)(v & 0xff);
    w.buf[w.pos + 1] = (char)((v >> 8) & 0xff);
    w.buf[w.pos + 2] = (char)((v >> 16) & 0xff);
    w.buf[w.pos + 3] = (char)((v >> 24) & 0xff);
    w.pos += 4;
}

fn void write_fixed64(WireWriter* w, ulong v) {
    if (w.pos + 8 > w.cap) {
        w.overflow = true;
        return;
    }
    w.buf[w.pos]     = (char)(v & 0xff);
    w.buf[w.pos + 1] = (char)((v >> 8) & 0xff);
    w.buf[w.pos + 2] = (char)((v >> 16) & 0xff);
    w.buf[w.pos + 3] = (char)((v >> 24) & 0xff);
    w.buf[w.pos + 4] = (char)((v >> 32) & 0xff);
    w.buf[w.pos + 5] = (char)((v >> 40) & 0xff);
    w.buf[w.pos + 6] = (char)((v >> 48) & 0xff);
    w.buf[w.pos + 7] = (char)((v >> 56) & 0xff);
    w.pos += 8;
}

fn void write_len_prefixed(WireWriter* w, char* data, usz len) {
    write_varint64(w, (ulong)len);
    write_bytes(w, data, len);
}

fn bool reader_eof(WireReader* r) {
    return r.pos >= r.len;
}

fn ulong read_varint64(WireReader* r) {
    ulong result = 0;
    uint shift = 0;
    for (uint i = 0; i < 10; i++) {
        if (r.pos >= r.len) {
            r.err = true;
            return 0;
        }
        ulong b = (ulong)(char)r.buf[r.pos++];
        if (i == 9 && (b & 0xfe) != 0) {
            // 10th byte can only have bit 0 set for valid 64-bit unsigned varint
            r.err = true;
            return 0;
        }
        result |= (b & 0x7f) << shift;
        if ((b & 0x80) == 0) {
            return result;
        }
        shift += 7;
    }
    r.err = true;
    return 0;
}

fn bool read_tag(WireReader* r, uint* out_field, uint* out_wire) {
    ulong tag = read_varint64(r);
    if (r.err) return false;
    if (tag > 0xffffffff) {
        r.err = true;
        return false;
    }
    uint wtype = (uint)(tag & 7);
    uint fnum = (uint)(tag >> 3);
    if (!valid_field_num(fnum) || wtype > WIRE_I32) {
        r.err = true;
        return false;
    }
    *out_field = fnum;
    *out_wire = wtype;
    return true;
}

fn uint read_fixed32(WireReader* r) {
    if (r.pos + 4 > r.len) {
        r.err = true;
        return 0;
    }
    uint b0 = (uint)(char)r.buf[r.pos];
    uint b1 = (uint)(char)r.buf[r.pos + 1];
    uint b2 = (uint)(char)r.buf[r.pos + 2];
    uint b3 = (uint)(char)r.buf[r.pos + 3];
    r.pos += 4;
    return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24);
}

fn ulong read_fixed64(WireReader* r) {
    if (r.pos + 8 > r.len) {
        r.err = true;
        return 0;
    }
    ulong lo = (ulong)read_fixed32(r);
    ulong hi = (ulong)read_fixed32(r);
    return lo | (hi << 32);
}

fn bool read_len_slice(WireReader* r, char** out_ptr, usz* out_len) {
    ulong n = read_varint64(r);
    if (r.err) return false;
    if (n > (ulong)(r.len - r.pos)) {
        r.err = true;
        return false;
    }
    *out_ptr = &r.buf[r.pos];
    *out_len = (usz)n;
    r.pos += (usz)n;
    return true;
}

fn bool skip_field(WireReader* r, uint field_num, uint wire_type, uint depth) {
    if (depth > MAX_DEPTH) {
        r.err = true;
        return false;
    }
    switch (wire_type) {
        case WIRE_VARINT:
            read_varint64(r);
            return !r.err;
        case WIRE_I64:
            read_fixed64(r);
            return !r.err;
        case WIRE_LEN:
            char* p = null;
            usz n = 0;
            return read_len_slice(r, &p, &n);
        case WIRE_SGROUP:
            while (!reader_eof(r)) {
                uint sub_f = 0;
                uint sub_w = 0;
                if (!read_tag(r, &sub_f, &sub_w)) return false;
                if (sub_w == WIRE_EGROUP) {
                    if (sub_f != field_num) {
                        r.err = true;
                        return false;
                    }
                    return true;
                }
                if (!skip_field(r, sub_f, sub_w, depth + 1)) return false;
            }
            r.err = true;
            return false;
        case WIRE_EGROUP:
            r.err = true;
            return false;
        case WIRE_I32:
            read_fixed32(r);
            return !r.err;
        default:
            r.err = true;
            return false;
    }
}
