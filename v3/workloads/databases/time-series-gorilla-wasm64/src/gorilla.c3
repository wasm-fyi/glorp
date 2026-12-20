module gorilla;
import bitstream;

fn uint clz64(ulong x) {
    if (x == 0) return 64;
    uint n = 0;
    if ((x >> 32) == 0) { n += 32; x <<= 32; }
    if ((x >> 48) == 0) { n += 16; x <<= 16; }
    if ((x >> 56) == 0) { n += 8;  x <<= 8;  }
    if ((x >> 60) == 0) { n += 4;  x <<= 4;  }
    if ((x >> 62) == 0) { n += 2;  x <<= 2;  }
    if ((x >> 63) == 0) { n += 1; }
    return n;
}

fn uint ctz64(ulong x) {
    if (x == 0) return 64;
    uint n = 0;
    if ((x & 0xFFFF_FFFFul) == 0) { n += 32; x >>= 32; }
    if ((x & 0xFFFFul) == 0)      { n += 16; x >>= 16; }
    if ((x & 0xFFul) == 0)        { n += 8;  x >>= 8;  }
    if ((x & 0xFul) == 0)         { n += 4;  x >>= 4;  }
    if ((x & 0x3ul) == 0)         { n += 2;  x >>= 2;  }
    if ((x & 0x1ul) == 0)         { n += 1; }
    return n;
}

fn ulong dbl_to_u64(double v) @inline {
    return *(ulong*)&v;
}

fn double u64_to_dbl(ulong bits) @inline {
    return *(double*)&bits;
}

fn usz compress(long* ts, double* vals, usz count, char* out_buf, usz out_cap) {
    BitWriter bw;
    bw.init(out_buf, out_cap);

    bw.write_bits((ulong)count, 32);
    if (count == 0) {
        return bw.finish();
    }

    // First point: full 64-bit timestamp and 64-bit float bits
    long prev_ts = ts[0];
    ulong prev_val = dbl_to_u64(vals[0]);
    bw.write_bits((ulong)prev_ts, 64);
    bw.write_bits(prev_val, 64);

    if (count == 1) {
        return bw.finish();
    }

    long prev_delta = ts[1] - prev_ts;
    bw.write_bits((ulong)prev_delta, 32);
    prev_ts = ts[1];

    uint prev_lead = 64;
    uint prev_trail = 0;
    bool has_window = false;

    // Encode second value XOR against first value, then remaining pairs
    for (usz i = 1; i < count; i++) {
        if (i >= 2) {
            long cur_ts = ts[i];
            long delta = cur_ts - prev_ts;
            long dod = delta - prev_delta;
            prev_ts = cur_ts;
            prev_delta = delta;

            if (dod == 0) {
                bw.write_bit(0);
            } else if (dod >= -63 && dod <= 64) {
                bw.write_bits(0b10ul, 2);
                bw.write_bits((ulong)(dod + 63), 7);
            } else if (dod >= -255 && dod <= 256) {
                bw.write_bits(0b110ul, 3);
                bw.write_bits((ulong)(dod + 255), 9);
            } else if (dod >= -2047 && dod <= 2048) {
                bw.write_bits(0b1110ul, 4);
                bw.write_bits((ulong)(dod + 2047), 12);
            } else {
                bw.write_bits(0b1111ul, 4);
                bw.write_bits((ulong)dod, 64);
            }
        }

        ulong cur_val = dbl_to_u64(vals[i]);
        ulong xor_val = cur_val ^ prev_val;
        prev_val = cur_val;

        if (xor_val == 0) {
            bw.write_bit(0);
        } else {
            bw.write_bit(1);
            uint lead = clz64(xor_val);
            uint trail = ctz64(xor_val);
            if (lead > 31) lead = 31;

            if (has_window && lead >= prev_lead && trail >= prev_trail) {
                bw.write_bit(0);
                uint meaningful_len = 64 - prev_lead - prev_trail;
                bw.write_bits(xor_val >> prev_trail, meaningful_len);
            } else {
                bw.write_bit(1);
                uint meaningful_len = 64 - lead - trail;
                bw.write_bits((ulong)lead, 5);
                bw.write_bits((ulong)(meaningful_len - 1), 6);
                bw.write_bits(xor_val >> trail, meaningful_len);
                prev_lead = lead;
                prev_trail = trail;
                has_window = true;
            }
        }
    }

    return bw.finish();
}

fn usz decompress(char* in_buf, usz in_len, long* out_ts, double* out_vals, usz max_count) {
    BitReader br;
    br.init(in_buf, in_len);

    usz count = (usz)br.read_bits(32);
    if (count == 0 || count > max_count) {
        return 0;
    }

    long prev_ts = (long)br.read_bits(64);
    ulong prev_val = br.read_bits(64);
    out_ts[0] = prev_ts;
    out_vals[0] = u64_to_dbl(prev_val);

    if (count == 1) {
        return 1;
    }

    long prev_delta = (long)(int)br.read_bits(32);
    prev_ts += prev_delta;
    out_ts[1] = prev_ts;

    uint prev_lead = 64;
    uint prev_trail = 0;

    for (usz i = 1; i < count; i++) {
        if (i >= 2) {
            long dod = 0;
            if (br.read_bit() == 0) {
                dod = 0;
            } else if (br.read_bit() == 0) {
                dod = (long)br.read_bits(7) - 63;
            } else if (br.read_bit() == 0) {
                dod = (long)br.read_bits(9) - 255;
            } else if (br.read_bit() == 0) {
                dod = (long)br.read_bits(12) - 2047;
            } else {
                dod = (long)br.read_bits(64);
            }
            long delta = prev_delta + dod;
            prev_ts += delta;
            prev_delta = delta;
            out_ts[i] = prev_ts;
        }

        ulong cur_val = prev_val;
        if (br.read_bit() == 1) {
            if (br.read_bit() == 0) {
                uint len = 64 - prev_lead - prev_trail;
                ulong bits = br.read_bits(len);
                cur_val = prev_val ^ (bits << prev_trail);
            } else {
                uint lead = (uint)br.read_bits(5);
                uint len = (uint)br.read_bits(6) + 1;
                uint trail = 64 - lead - len;
                ulong bits = br.read_bits(len);
                cur_val = prev_val ^ (bits << trail);
                prev_lead = lead;
                prev_trail = trail;
            }
        }
        prev_val = cur_val;
        out_vals[i] = u64_to_dbl(cur_val);
    }

    return count;
}
