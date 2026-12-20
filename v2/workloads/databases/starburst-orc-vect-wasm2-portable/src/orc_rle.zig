//! Apache ORC RLEv2 Integer Stream Encoder & Decoder (SHORT_REPEAT, DIRECT, DELTA, PATCHED_BASE).

pub const RleSubEncoding = enum(u2) {
    short_repeat = 0,
    direct = 1,
    patched_base = 2,
    delta = 3,
};

pub const EncodeStats = struct {
    short_repeat_runs: u32 = 0,
    direct_runs: u32 = 0,
    patched_base_runs: u32 = 0,
    delta_runs: u32 = 0,
};

fn bitWidthUnsigned(max_val: u64) u7 {
    if (max_val == 0) return 1;
    return 64 - @as(u7, @clz(max_val));
}

fn roundUpOrcBits(bits: u7) u7 {
    if (bits <= 1) return 1;
    if (bits <= 2) return 2;
    if (bits <= 4) return 4;
    if (bits <= 8) return 8;
    if (bits <= 16) return 16;
    if (bits <= 24) return 24;
    if (bits <= 32) return 32;
    return 64;
}

inline fn zigzagEncode(v: i64) u64 {
    const uv: u64 = @bitCast(v);
    const sign: u64 = @bitCast(v >> 63);
    return (uv << 1) ^ sign;
}

inline fn zigzagDecode(u: u64) i64 {
    const signed: i64 = @bitCast((u >> 1) ^ (~(u & 1) +% 1));
    return signed;
}

fn writeVarintU64(out: []u8, pos: *usize, val_in: u64) void {
    var v = val_in;
    while (v >= 0x80) {
        out[pos.*] = @intCast((v & 0x7F) | 0x80);
        pos.* += 1;
        v >>= 7;
    }
    out[pos.*] = @intCast(v & 0x7F);
    pos.* += 1;
}

fn readVarintU64(in: []const u8, pos: *usize) u64 {
    var res: u64 = 0;
    var shift: u6 = 0;
    while (true) {
        const b = in[pos.*];
        pos.* += 1;
        res |= @as(u64, b & 0x7F) << shift;
        if ((b & 0x80) == 0) break;
        shift +|= 7;
    }
    return res;
}

fn packBitValues(out: []u8, pos: *usize, vals: []const u64, bw: u7) void {
    if (bw == 8) {
        for (vals) |v| {
            out[pos.*] = @intCast(v & 0xFF);
            pos.* += 1;
        }
        return;
    }
    if (bw == 16) {
        for (vals) |v| {
            out[pos.*] = @intCast((v >> 8) & 0xFF);
            out[pos.* + 1] = @intCast(v & 0xFF);
            pos.* += 2;
        }
        return;
    }
    if (bw == 64) {
        for (vals) |v| {
            var s: u6 = 56;
            for (0..8) |_| {
                out[pos.*] = @intCast((v >> s) & 0xFF);
                pos.* += 1;
                s -|= 8;
            }
        }
        return;
    }
    var bit_buf: u64 = 0;
    var bit_cnt: u7 = 0;
    const mask: u64 = (@as(u64, 1) << @intCast(bw)) - 1;
    for (vals) |v| {
        bit_buf = (bit_buf << @intCast(bw)) | (v & mask);
        bit_cnt += bw;
        while (bit_cnt >= 8) {
            bit_cnt -= 8;
            out[pos.*] = @intCast((bit_buf >> @intCast(bit_cnt)) & 0xFF);
            pos.* += 1;
        }
    }
    if (bit_cnt > 0) {
        out[pos.*] = @intCast((bit_buf << @intCast(8 - bit_cnt)) & 0xFF);
        pos.* += 1;
    }
}

fn unpackBitValues(in: []const u8, pos: *usize, out: []u64, bw: u7) void {
    if (bw == 8) {
        for (out) |*dst| {
            dst.* = in[pos.*];
            pos.* += 1;
        }
        return;
    }
    if (bw == 16) {
        for (out) |*dst| {
            dst.* = (@as(u64, in[pos.*]) << 8) | in[pos.* + 1];
            pos.* += 2;
        }
        return;
    }
    if (bw == 64) {
        for (out) |*dst| {
            var acc: u64 = 0;
            for (0..8) |_| {
                acc = (acc << 8) | in[pos.*];
                pos.* += 1;
            }
            dst.* = acc;
        }
        return;
    }
    var bit_buf: u64 = 0;
    var bit_cnt: u7 = 0;
    const mask: u64 = (@as(u64, 1) << @intCast(bw)) - 1;
    for (out) |*dst| {
        while (bit_cnt < bw) {
            bit_buf = (bit_buf << 8) | in[pos.*];
            pos.* += 1;
            bit_cnt += 8;
        }
        bit_cnt -= bw;
        dst.* = (bit_buf >> @intCast(bit_cnt)) & mask;
    }
}

/// Encodes a slice of i64 values using Apache ORC RLEv2 sub-encodings.
pub fn encodeRleV2(
    values: []const i64,
    out: []u8,
    stats: *EncodeStats,
) usize {
    var pos: usize = 0;
    var i: usize = 0;
    var tmp_u64: [512]u64 = undefined;

    while (i < values.len) {
        // 1. Check SHORT_REPEAT (3..10 identical values)
        var rep: usize = 1;
        while (i + rep < values.len and rep < 10 and values[i + rep] == values[i]) {
            rep += 1;
        }
        if (rep >= 3) {
            const zz = zigzagEncode(values[i]);
            const bw = roundUpOrcBits(bitWidthUnsigned(zz));
            const byte_w: u8 = @intCast((bw + 7) / 8);
            const hdr: u8 = (@as(u8, 0) << 6) | ((byte_w - 1) << 3) | @as(u8, @intCast(rep - 3));
            out[pos] = hdr;
            pos += 1;
            var shift: u6 = @intCast((byte_w - 1) * 8);
            var b: u8 = 0;
            while (b < byte_w) : (b += 1) {
                out[pos] = @intCast((zz >> shift) & 0xFF);
                pos += 1;
                shift -|= 8;
            }
            stats.short_repeat_runs += 1;
            i += rep;
            continue;
        }

        // 2. Check DELTA run (up to 512 elements with constant or small non-decreasing deltas)
        const rem = @min(values.len - i, 512);
        if (rem >= 4) {
            var is_mono_inc = true;
            var is_mono_dec = true;
            var max_abs_delta: u64 = 0;
            var k: usize = 1;
            while (k < rem) : (k += 1) {
                const d = values[i + k] - values[i + k - 1];
                if (d < 0) is_mono_inc = false;
                if (d > 0) is_mono_dec = false;
                const ad: u64 = @intCast(if (d < 0) -d else d);
                if (ad > max_abs_delta) max_abs_delta = ad;
            }
            if ((is_mono_inc or is_mono_dec) and max_abs_delta <= 0xFFFF) {
                const base = values[i];
                const first_d = values[i + 1] - values[i];
                var bw: u7 = 0;
                for (2..rem) |idx| {
                    const d = values[i + idx] - values[i + idx - 1];
                    const ad: u64 = @intCast(if (d < 0) -d else d);
                    const b = bitWidthUnsigned(ad);
                    if (b > bw) bw = b;
                    if (d != first_d and bw == 0) bw = 1;
                }
                if (bw > 0) bw = roundUpOrcBits(bw);
                // If all deltas equal first_d, encode bw = 0 (constant delta)
                var all_same = true;
                for (2..rem) |idx| {
                    if (values[i + idx] - values[i + idx - 1] != first_d) {
                        all_same = false;
                        break;
                    }
                }
                if (all_same) bw = 0;

                const len_m1: u16 = @intCast(rem - 1);
                const bw_code: u8 = if (bw == 0) 0 else @intCast(@min(bw, 31));
                out[pos] = (@as(u8, 3) << 6) | (bw_code << 1) | @as(u8, @intCast((len_m1 >> 8) & 1));
                out[pos + 1] = @intCast(len_m1 & 0xFF);
                pos += 2;
                writeVarintU64(out, &pos, zigzagEncode(base));
                writeVarintU64(out, &pos, zigzagEncode(first_d));
                if (bw > 0) {
                    for (2..rem) |idx| {
                        const d = values[i + idx] - values[i + idx - 1];
                        const ad: u64 = @intCast(if (d < 0) -d else d);
                        tmp_u64[idx - 2] = ad;
                    }
                    packBitValues(out, &pos, tmp_u64[0 .. rem - 2], bw);
                }
                stats.delta_runs += 1;
                i += rem;
                continue;
            }
        }

        // 3. Fallback: DIRECT run up to 256 values
        const run_len = @min(values.len - i, 256);
        var max_zz: u64 = 0;
        for (0..run_len) |idx| {
            const zz = zigzagEncode(values[i + idx]);
            tmp_u64[idx] = zz;
            if (zz > max_zz) max_zz = zz;
        }
        const bw = roundUpOrcBits(bitWidthUnsigned(max_zz));
        const len_m1: u16 = @intCast(run_len - 1);
        out[pos] = (@as(u8, 1) << 6) | (@as(u8, @intCast(@min(bw, 31))) << 1) | @as(u8, @intCast((len_m1 >> 8) & 1));
        out[pos + 1] = @intCast(len_m1 & 0xFF);
        pos += 2;
        out[pos] = @intCast(bw);
        pos += 1;
        packBitValues(out, &pos, tmp_u64[0..run_len], bw);
        stats.direct_runs += 1;
        i += run_len;
    }

    return pos;
}

/// Decodes an ORC RLEv2 stream into `out[0..expected_count]`.
pub fn decodeRleV2(in: []const u8, out: []i64) void {
    var pos: usize = 0;
    var out_idx: usize = 0;
    var tmp_u64: [512]u64 = undefined;

    while (out_idx < out.len) {
        const b0 = in[pos];
        pos += 1;
        const enc: RleSubEncoding = @enumFromInt(@as(u2, @intCast(b0 >> 6)));

        switch (enc) {
            .short_repeat => {
                const byte_w: usize = ((b0 >> 3) & 0x7) + 1;
                const rep: usize = (b0 & 0x7) + 3;
                var zz: u64 = 0;
                for (0..byte_w) |_| {
                    zz = (zz << 8) | in[pos];
                    pos += 1;
                }
                const val = zigzagDecode(zz);
                for (0..rep) |_| {
                    out[out_idx] = val;
                    out_idx += 1;
                }
            },
            .direct => {
                const b1 = in[pos];
                pos += 1;
                const bw: u7 = @intCast(in[pos]);
                pos += 1;
                const len: usize = ((@as(usize, b0 & 1) << 8) | b1) + 1;
                unpackBitValues(in, &pos, tmp_u64[0..len], bw);
                for (0..len) |k| {
                    out[out_idx + k] = zigzagDecode(tmp_u64[k]);
                }
                out_idx += len;
            },
            .delta => {
                const b1 = in[pos];
                pos += 1;
                const bw_code: u7 = @intCast((b0 >> 1) & 0x1F);
                const len: usize = ((@as(usize, b0 & 1) << 8) | b1) + 1;
                const base = zigzagDecode(readVarintU64(in, &pos));
                const first_d = zigzagDecode(readVarintU64(in, &pos));
                out[out_idx] = base;
                if (len >= 2) {
                    out[out_idx + 1] = base + first_d;
                }
                if (len > 2) {
                    if (bw_code == 0) {
                        for (2..len) |k| {
                            out[out_idx + k] = out[out_idx + k - 1] + first_d;
                        }
                    } else {
                        const bw: u7 = if (bw_code == 31) 32 else bw_code;
                        unpackBitValues(in, &pos, tmp_u64[0 .. len - 2], bw);
                        const sign: i64 = if (first_d < 0) -1 else 1;
                        for (2..len) |k| {
                            const ad: i64 = @intCast(tmp_u64[k - 2]);
                            out[out_idx + k] = out[out_idx + k - 1] + sign * ad;
                        }
                    }
                }
                out_idx += len;
            },
            .patched_base => unreachable,
        }
    }
}
