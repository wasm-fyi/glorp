module bitstream;

struct BitWriter {
    char* buf;
    usz cap;
    usz byte_pos;
    ulong accum;
    uint bit_count;
}

struct BitReader {
    char* buf;
    usz byte_len;
    usz byte_pos;
    ulong accum;
    uint bit_count;
}

fn void BitWriter.init(BitWriter* w, char* buf, usz cap) {
    w.buf = buf;
    w.cap = cap;
    w.byte_pos = 0;
    w.accum = 0;
    w.bit_count = 0;
}

fn void BitWriter.write_bits(BitWriter* w, ulong val, uint nbits) {
    if (nbits == 0) return;
    ulong masked = (nbits == 64) ? val : (val & ((1ul << nbits) - 1ul));
    uint rem = nbits;
    while (rem > 0) {
        uint room = 64 - w.bit_count;
        uint take = (rem < room) ? rem : room;
        uint shift = rem - take;
        ulong chunk = (masked >> shift) & ((take == 64) ? 0xFFFF_FFFF_FFFF_FFFFul : ((1ul << take) - 1ul));
        w.accum = (w.accum << take) | chunk;
        w.bit_count += take;
        rem -= take;
        while (w.bit_count >= 8) {
            w.bit_count -= 8;
            if (w.byte_pos < w.cap) {
                w.buf[w.byte_pos++] = (char)((w.accum >> w.bit_count) & 0xFFul);
            }
        }
        if (w.bit_count == 0) {
            w.accum = 0;
        } else {
            w.accum &= (1ul << w.bit_count) - 1ul;
        }
    }
}

fn void BitWriter.write_bit(BitWriter* w, uint bit) {
    w.write_bits((ulong)(bit & 1u), 1);
}

fn usz BitWriter.finish(BitWriter* w) {
    if (w.bit_count > 0) {
        if (w.byte_pos < w.cap) {
            w.buf[w.byte_pos++] = (char)((w.accum << (8 - w.bit_count)) & 0xFFul);
        }
        w.bit_count = 0;
        w.accum = 0;
    }
    return w.byte_pos;
}

fn void BitReader.init(BitReader* r, char* buf, usz byte_len) {
    r.buf = buf;
    r.byte_len = byte_len;
    r.byte_pos = 0;
    r.accum = 0;
    r.bit_count = 0;
}

fn ulong BitReader.read_bits(BitReader* r, uint nbits) {
    if (nbits == 0) return 0;
    ulong out = 0;
    uint rem = nbits;
    while (rem > 0) {
        if (r.bit_count == 0) {
            if (r.byte_pos < r.byte_len) {
                r.accum = (ulong)r.buf[r.byte_pos++];
            } else {
                r.accum = 0;
            }
            r.bit_count = 8;
        }
        uint take = (rem < r.bit_count) ? rem : r.bit_count;
        uint shift = r.bit_count - take;
        ulong mask = (1ul << take) - 1ul;
        out = (out << take) | ((r.accum >> shift) & mask);
        r.bit_count -= take;
        rem -= take;
    }
    return out;
}

fn uint BitReader.read_bit(BitReader* r) {
    return (uint)r.read_bits(1);
}
