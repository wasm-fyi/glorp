// CBOR major-type uint/array/map encoder and decoder in a scratch buffer.

const BUF_SIZE = 1024;

fn writeCborHead(buf: []u8, pos: *usize, major: u8, val: u32) void {
    const m: u8 = major << 5;
    if (val < 24) {
        buf[pos.*] = m | @as(u8, @intCast(val));
        pos.* += 1;
    } else if (val < 256) {
        buf[pos.*] = m | 24;
        buf[pos.* + 1] = @intCast(val);
        pos.* += 2;
    } else if (val < 65536) {
        buf[pos.*] = m | 25;
        buf[pos.* + 1] = @intCast((val >> 8) & 0xFF);
        buf[pos.* + 2] = @intCast(val & 0xFF);
        pos.* += 3;
    } else {
        buf[pos.*] = m | 26;
        buf[pos.* + 1] = @intCast((val >> 24) & 0xFF);
        buf[pos.* + 2] = @intCast((val >> 16) & 0xFF);
        buf[pos.* + 3] = @intCast((val >> 8) & 0xFF);
        buf[pos.* + 4] = @intCast(val & 0xFF);
        pos.* += 5;
    }
}

fn readCborHead(buf: []const u8, pos: *usize) struct { major: u8, val: u32 } {
    const b = buf[pos.*];
    pos.* += 1;
    const major = b >> 5;
    const ai = b & 31;
    if (ai < 24) return .{ .major = major, .val = ai };
    if (ai == 24) {
        const v: u32 = buf[pos.*];
        pos.* += 1;
        return .{ .major = major, .val = v };
    }
    if (ai == 25) {
        const v: u32 = (@as(u32, buf[pos.*]) << 8) | buf[pos.* + 1];
        pos.* += 2;
        return .{ .major = major, .val = v };
    }
    const v: u32 = (@as(u32, buf[pos.*]) << 24) | (@as(u32, buf[pos.* + 1]) << 16) |
        (@as(u32, buf[pos.* + 2]) << 8) | buf[pos.* + 3];
    pos.* += 4;
    return .{ .major = major, .val = v };
}

export fn benchmark() u32 {
    var enc: [BUF_SIZE]u8 = undefined;
    var wire: [BUF_SIZE]u8 = undefined;
    var seed: u32 = 0x4342_4F52;
    var hash: u32 = 0x811C_9DC5;

    for (0..64) |_| {
        var wpos: usize = 0;
        const map_entries: u32 = 16;
        writeCborHead(&enc, &wpos, 5, map_entries); // major 5: map
        for (0..map_entries) |k| {
            writeCborHead(&enc, &wpos, 0, @intCast(k * 17 + 3)); // key uint
            const arr_len: u32 = 4;
            writeCborHead(&enc, &wpos, 4, arr_len); // value: array of 4 uints
            for (0..arr_len) |_| {
                seed = seed *% 1664525 +% 1013904223;
                const val = (seed >> 12) & 0x3FFFF;
                writeCborHead(&enc, &wpos, 0, val);
            }
        }

        @memcpy(wire[0..wpos], enc[0..wpos]);

        var rpos: usize = 0;
        const mhdr = readCborHead(wire[0..wpos], &rpos);
        hash ^= (@as(u32, mhdr.major) << 16) | mhdr.val;
        for (0..mhdr.val) |_| {
            const khdr = readCborHead(wire[0..wpos], &rpos);
            const ahdr = readCborHead(wire[0..wpos], &rpos);
            var sum: u32 = khdr.val;
            for (0..ahdr.val) |_| {
                const vhdr = readCborHead(wire[0..wpos], &rpos);
                sum +%= vhdr.val;
            }
            hash = (hash *% 16777619) ^ sum;
        }
    }
    return hash;
}
