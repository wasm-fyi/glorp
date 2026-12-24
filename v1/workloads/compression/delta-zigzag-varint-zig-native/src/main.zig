// Delta encoding + ZigZag signed mapping + LEB128 varint byte packing on monotonic sensor series.

export fn benchmark() u32 {
    const n: usize = 512;
    var series: [n]i32 = undefined;
    var packed_buf: [n * 5]u8 = undefined;
    var packed_copy: [n * 5]u8 = undefined;

    // Synthesize mostly monotonic sensor series with occasional jitter dips
    var rng: u32 = 0x9182_7364;
    var val: i32 = 10000;
    for (0..n) |i| {
        rng = rng *% 1664525 +% 1013904223;
        const step: i32 = @as(i32, @intCast((rng >> 20) & 127)) -% 24;
        val +%= step;
        series[i] = val;
    }

    // Delta -> ZigZag -> LEB128 encode
    var out_len: usize = 0;
    var prev: i32 = 0;
    for (0..n) |i| {
        const delta = series[i] -% prev;
        prev = series[i];
        const u_delta: u32 = @bitCast(delta);
        const sign_mask: u32 = @bitCast(delta >> 31);
        var zz: u32 = (u_delta << 1) ^ sign_mask;

        while (true) {
            var byte: u8 = @truncate(zz & 0x7F);
            zz >>= 7;
            if (zz != 0) byte |= 0x80;
            packed_buf[out_len] = byte;
            out_len += 1;
            if (zz == 0) break;
        }
    }

    @memcpy(packed_copy[0..out_len], packed_buf[0..out_len]);

    // Decode back and verify round-trip while hashing packed stream
    var hash: u32 = @as(u32, @intCast(out_len)) *% 0x9E37_79B9;
    var pos: usize = 0;
    var rec: i32 = 0;
    var mismatches: u32 = 0;

    for (0..n) |i| {
        var zz: u32 = 0;
        var shift: u5 = 0;
        while (pos < out_len) {
            const b = packed_copy[pos];
            pos += 1;
            hash ^= b;
            hash *%= 0x0100_0193;
            zz |= @as(u32, b & 0x7F) << shift;
            if ((b & 0x80) == 0) break;
            shift +%= 7;
        }
        const delta: i32 = @bitCast((zz >> 1) ^ (0 -% (zz & 1)));
        rec +%= delta;
        if (rec != series[i]) mismatches +%= 1;
    }

    return hash ^ (mismatches << 24);
}
