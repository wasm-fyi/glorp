const BUF_SIZE: usize = 2048;

var enc_src: [BUF_SIZE]u8 = undefined;
var enc_buf: [BUF_SIZE]u8 = undefined;

fn encodePrefixInt(buf: [*]u8, pos: usize, val_in: u32, prefix_bits: u5, first_mask: u8) usize {
    const max_prefix: u32 = (@as(u32, 1) << prefix_bits) - 1;
    if (val_in < max_prefix) {
        buf[pos] = first_mask | @as(u8, @truncate(val_in));
        return pos + 1;
    }
    buf[pos] = first_mask | @as(u8, @truncate(max_prefix));
    var rem = val_in - max_prefix;
    var p = pos + 1;
    while (rem >= 128) {
        buf[p] = @as(u8, @truncate(rem & 0x7f)) | 0x80;
        rem >>= 7;
        p += 1;
    }
    buf[p] = @truncate(rem);
    return p + 1;
}

export fn benchmark() u32 {
    const static_weights = [16]u32{
        101, 203, 307, 409, 521, 631, 743, 853,
        967, 1087, 1193, 1301, 1423, 1543, 1657, 1777,
    };

    var seed: u32 = 0x48504143;
    var pos: usize = 0;
    var count: u32 = 0;
    var prefixes: [320]u5 = undefined;

    while (count < 320 and pos + 8 < BUF_SIZE) : (count += 1) {
        seed = seed *% 1664525 +% 1013904223;
        const pbits: u5 = @truncate(4 +% ((seed >> 28) & 3)); // 4..7 bit prefix
        prefixes[count] = pbits;
        const val: u32 = if ((seed & 3) == 0)
            (seed >> 16) & 15
        else
            (seed >> 12) & 0x3ffff;
        pos = encodePrefixInt(&enc_src, pos, val, pbits, 0x80);
    }
    const total_len = pos;

    @memcpy(&enc_buf, &enc_src);

    // Decode HPACK prefix integers and look up static table weights
    var acc: u32 = 2166136261;
    var cur: usize = 0;
    var idx: u32 = 0;
    while (idx < count and cur < total_len) : (idx += 1) {
        const pbits = prefixes[idx];
        const max_prefix: u32 = (@as(u32, 1) << pbits) - 1;
        var val: u32 = @as(u32, enc_buf[cur]) & max_prefix;
        cur += 1;
        if (val == max_prefix) {
            var shift: u5 = 0;
            while (cur < total_len) {
                const b = enc_buf[cur];
                cur += 1;
                val +%= @as(u32, b & 0x7f) << shift;
                if ((b & 0x80) == 0) break;
                if (shift < 25) shift += 7;
            }
        }
        const st_w = static_weights[val & 15];
        acc = (acc ^ val ^ st_w) *% 16777619;
    }
    return acc ^ @as(u32, @intCast(cur));
}
