// MessagePack fixarray/fixmap encoder and scanner for nested integer records.

const BUF_SIZE = 1024;

fn writeUint(buf: []u8, pos: *usize, v: u32) void {
    if (v <= 0x7F) {
        buf[pos.*] = @intCast(v);
        pos.* += 1;
    } else if (v <= 0xFF) {
        buf[pos.*] = 0xCC;
        buf[pos.* + 1] = @intCast(v);
        pos.* += 2;
    } else if (v <= 0xFFFF) {
        buf[pos.*] = 0xCD;
        buf[pos.* + 1] = @intCast((v >> 8) & 0xFF);
        buf[pos.* + 2] = @intCast(v & 0xFF);
        pos.* += 3;
    } else {
        buf[pos.*] = 0xCE;
        buf[pos.* + 1] = @intCast((v >> 24) & 0xFF);
        buf[pos.* + 2] = @intCast((v >> 16) & 0xFF);
        buf[pos.* + 3] = @intCast((v >> 8) & 0xFF);
        buf[pos.* + 4] = @intCast(v & 0xFF);
        pos.* += 5;
    }
}

fn readUint(buf: []const u8, pos: *usize) u32 {
    const b = buf[pos.*];
    pos.* += 1;
    if (b <= 0x7F) return b;
    if (b == 0xCC) {
        const v: u32 = buf[pos.*];
        pos.* += 1;
        return v;
    }
    if (b == 0xCD) {
        const v: u32 = (@as(u32, buf[pos.*]) << 8) | buf[pos.* + 1];
        pos.* += 2;
        return v;
    }
    const v: u32 = (@as(u32, buf[pos.*]) << 24) | (@as(u32, buf[pos.* + 1]) << 16) |
        (@as(u32, buf[pos.* + 2]) << 8) | buf[pos.* + 3];
    pos.* += 4;
    return v;
}

export fn benchmark() u32 {
    var out: [BUF_SIZE]u8 = undefined;
    var rx: [BUF_SIZE]u8 = undefined;
    var seed: u32 = 0x4D53_4750;
    var acc: u32 = 0x9E37_79B9;

    for (0..64) |_| {
        var pos: usize = 0;
        const n_recs: u8 = 12;
        out[pos] = 0x90 | n_recs; // fixarray of 12 fixmaps
        pos += 1;
        for (0..n_recs) |r| {
            out[pos] = 0x80 | 3; // fixmap with 3 key-value pairs
            pos += 1;
            for (0..3) |k| {
                writeUint(&out, &pos, @intCast(k + 1));
                seed = seed *% 1664525 +% 1013904223;
                const val = (seed >> 11) +% @as(u32, @intCast(r * 13));
                writeUint(&out, &pos, val & 0x1FFFF);
            }
        }

        @memcpy(rx[0..pos], out[0..pos]);

        var rpos: usize = 0;
        const arr_len: usize = rx[rpos] & 0x0F;
        rpos += 1;
        for (0..arr_len) |_| {
            const map_len: usize = rx[rpos] & 0x0F;
            rpos += 1;
            var rsum: u32 = 0;
            for (0..map_len) |_| {
                const k = readUint(rx[0..pos], &rpos);
                const v = readUint(rx[0..pos], &rpos);
                rsum +%= k *% v;
            }
            acc = (acc *% 31) ^ rsum;
        }
    }
    return acc;
}
