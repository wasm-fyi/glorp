// Protobuf wire-format tagged varints, ZigZag sint32, and length-delimited submessages.

const BUF_SIZE = 1024;

fn zigzagEncode(v: i32) u32 {
    const u: u32 = @bitCast(v);
    return (u << 1) ^ @as(u32, @bitCast(v >> 31));
}

fn zigzagDecode(u: u32) i32 {
    return @bitCast((u >> 1) ^ (0 -% (u & 1)));
}

fn putVarint(buf: []u8, pos: *usize, val_in: u32) void {
    var v = val_in;
    while (v >= 0x80) {
        buf[pos.*] = @intCast((v & 0x7F) | 0x80);
        pos.* += 1;
        v >>= 7;
    }
    buf[pos.*] = @intCast(v);
    pos.* += 1;
}

fn getVarint(buf: []const u8, pos: *usize) u32 {
    var res: u32 = 0;
    var shift: u5 = 0;
    while (true) {
        const b = buf[pos.*];
        pos.* += 1;
        res |= @as(u32, b & 0x7F) << shift;
        if ((b & 0x80) == 0 or shift >= 28) break;
        shift += 7;
    }
    return res;
}

export fn benchmark() u32 {
    var sub: [128]u8 = undefined;
    var msg: [BUF_SIZE]u8 = undefined;
    var rx: [BUF_SIZE]u8 = undefined;
    var seed: u32 = 0x5052_4F54;
    var acc: u32 = 0x1234_5678;

    for (0..48) |_| {
        var mpos: usize = 0;
        for (0..12) |rec| {
            var spos: usize = 0;
            seed = seed *% 1664525 +% 1013904223;
            const s1: i32 = @as(i32, @bitCast(seed)) >> 14;
            seed = seed *% 1664525 +% 1013904223;
            const v2: u32 = (seed >> 10) & 0xFFFFF;

            putVarint(&sub, &spos, (1 << 3) | 0); // field 1: sint32
            putVarint(&sub, &spos, zigzagEncode(s1));
            putVarint(&sub, &spos, (2 << 3) | 0); // field 2: uint32
            putVarint(&sub, &spos, v2 +% @as(u32, @intCast(rec)));

            putVarint(&msg, &mpos, (3 << 3) | 2); // field 3: length-delimited submessage
            putVarint(&msg, &mpos, @intCast(spos));
            @memcpy(msg[mpos .. mpos + spos], sub[0..spos]);
            mpos += spos;
        }

        @memcpy(rx[0..mpos], msg[0..mpos]);

        var rpos: usize = 0;
        while (rpos < mpos) {
            const tag = getVarint(rx[0..mpos], &rpos);
            if ((tag & 7) == 2) {
                const len: usize = @intCast(getVarint(rx[0..mpos], &rpos));
                const end = rpos + len;
                while (rpos < end) {
                    const stag = getVarint(rx[0..end], &rpos);
                    const raw = getVarint(rx[0..end], &rpos);
                    if ((stag >> 3) == 1) {
                        acc = (acc *% 31) ^ @as(u32, @bitCast(zigzagDecode(raw)));
                    } else {
                        acc = (acc *% 31) ^ raw;
                    }
                }
            }
        }
    }
    return acc;
}
