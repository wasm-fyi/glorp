package main

BitWriter :: struct {
    buf:        []u8,
    byte_pos:   int,
    acc:        u64,
    bits_in:    u32,
    total_bits: int,
}

bit_writer_init :: proc "contextless" (buf: []u8) -> BitWriter {
    return BitWriter{
        buf        = buf,
        byte_pos   = 0,
        acc        = 0,
        bits_in    = 0,
        total_bits = 0,
    }
}

bit_writer_write_bits :: proc "contextless" (w: ^BitWriter, val: u32, nbits: u32) -> bool {
    if nbits == 0 {
        return true
    }
    if nbits > 32 {
        return false
    }
    mask: u64 = 0xffff_ffff if nbits == 32 else ((u64(1) << nbits) - 1)
    w.acc = (w.acc << nbits) | (u64(val) & mask)
    w.bits_in += nbits
    w.total_bits += int(nbits)

    for w.bits_in >= 8 {
        w.bits_in -= 8
        if w.byte_pos >= len(w.buf) {
            return false
        }
        w.buf[w.byte_pos] = u8((w.acc >> w.bits_in) & 0xff)
        w.byte_pos += 1
    }
    return true
}

bit_writer_flush :: proc "contextless" (w: ^BitWriter) -> bool {
    if w.bits_in > 0 {
        if w.byte_pos >= len(w.buf) {
            return false
        }
        pad := 8 - w.bits_in
        w.buf[w.byte_pos] = u8((w.acc << pad) & 0xff)
        w.byte_pos += 1
        w.bits_in = 0
        w.acc = 0
    }
    return true
}

BitReader :: struct {
    buf:        []u8,
    byte_pos:   int,
    acc:        u64,
    bits_in:    u32,
    total_bits: int,
    bits_read:  int,
}

bit_reader_init :: proc "contextless" (buf: []u8, total_bits: int) -> BitReader {
    return BitReader{
        buf        = buf,
        byte_pos   = 0,
        acc        = 0,
        bits_in    = 0,
        total_bits = total_bits,
        bits_read  = 0,
    }
}

bit_reader_refill :: proc "contextless" (r: ^BitReader) {
    for r.bits_in <= 56 && r.byte_pos < len(r.buf) {
        r.acc = (r.acc << 8) | u64(r.buf[r.byte_pos])
        r.byte_pos += 1
        r.bits_in += 8
    }
}

bit_reader_read_bits :: proc "contextless" (r: ^BitReader, nbits: u32) -> (u32, bool) {
    if nbits == 0 {
        return 0, true
    }
    if nbits > 32 || r.bits_read + int(nbits) > r.total_bits {
        return 0, false
    }
    if r.bits_in < nbits {
        bit_reader_refill(r)
        if r.bits_in < nbits {
            return 0, false
        }
    }
    r.bits_in -= nbits
    r.bits_read += int(nbits)
    mask: u64 = 0xffff_ffff if nbits == 32 else ((u64(1) << nbits) - 1)
    val := u32((r.acc >> r.bits_in) & mask)
    return val, true
}

bit_reader_read_bit :: proc "contextless" (r: ^BitReader) -> (u32, bool) {
    if r.bits_read >= r.total_bits {
        return 0, false
    }
    if r.bits_in == 0 {
        bit_reader_refill(r)
        if r.bits_in == 0 {
            return 0, false
        }
    }
    r.bits_in -= 1
    r.bits_read += 1
    return u32((r.acc >> r.bits_in) & 1), true
}

zigzag_encode :: proc "contextless" (v: i32) -> u32 {
    if v >= 0 {
        return u32(v) << 1
    }
    return (u32(-(v + 1)) << 1) + 1
}

zigzag_decode :: proc "contextless" (u: u32) -> i32 {
    if (u & 1) == 0 {
        return i32(u >> 1)
    }
    return -i32(u >> 1) - 1
}

rice_encode_u32 :: proc "contextless" (w: ^BitWriter, val: u32, k: u32) -> bool {
    if k > 15 {
        return false
    }
    q := val >> k
    rem := val & ((u32(1) << k) - 1)

    // Unary quotient: q zero bits followed by a '1' stop bit.
    for q >= 24 {
        if !bit_writer_write_bits(w, 0, 24) {
            return false
        }
        q -= 24
    }
    if q > 0 {
        if !bit_writer_write_bits(w, 0, q) {
            return false
        }
    }
    if !bit_writer_write_bits(w, 1, 1) {
        return false
    }
    if k > 0 {
        return bit_writer_write_bits(w, rem, k)
    }
    return true
}

rice_decode_u32 :: proc "contextless" (r: ^BitReader, k: u32) -> (u32, bool) {
    if k > 15 {
        return 0, false
    }
    q: u32 = 0
    for {
        b, ok := bit_reader_read_bit(r)
        if !ok {
            return 0, false
        }
        if b == 1 {
            break
        }
        q += 1
        if q > 0x00ff_ffff {
            return 0, false
        }
    }
    rem: u32 = 0
    if k > 0 {
        v, ok := bit_reader_read_bits(r, k)
        if !ok {
            return 0, false
        }
        rem = v
    }
    return (q << k) | rem, true
}

choose_optimal_k :: proc "contextless" (vals: []u32) -> u32 {
    best_k: u32 = 0
    best_bits: u64 = 0xffff_ffff_ffff_ffff
    for k: u32 = 0; k <= 12; k += 1 {
        bits: u64 = 0
        for v in vals {
            bits += u64(v >> k) + 1 + u64(k)
        }
        if bits < best_bits {
            best_bits = bits
            best_k = k
        }
    }
    return best_k
}
