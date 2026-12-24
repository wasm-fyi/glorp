// Signed (SLEB128) and unsigned (ULEB128) varint stream decoder with overflow guards.

const STREAM_CAP = 1024;

fn encodeUleb(buf: []u8, pos: *usize, v_in: u32) void {
    var v = v_in;
    while (true) {
        var b: u8 = @intCast(v & 0x7F);
        v >>= 7;
        if (v != 0) b |= 0x80;
        buf[pos.*] = b;
        pos.* += 1;
        if (v == 0) break;
    }
}

fn encodeSleb(buf: []u8, pos: *usize, v_in: i32) void {
    var v = v_in;
    while (true) {
        var b: u8 = @intCast(@as(u32, @bitCast(v)) & 0x7F);
        v >>= 7;
        const done = (v == 0 and (b & 0x40) == 0) or (v == -1 and (b & 0x40) != 0);
        if (!done) b |= 0x80;
        buf[pos.*] = b;
        pos.* += 1;
        if (done) break;
    }
}

fn decodeUleb(buf: []const u8, pos: *usize, err_cnt: *u32) u32 {
    var res: u32 = 0;
    var shift: u32 = 0;
    while (pos.* < buf.len) {
        const b = buf[pos.*];
        pos.* += 1;
        if (shift >= 35 or (shift == 28 and (b & 0xF0) != 0)) {
            err_cnt.* +%= 1;
            return res;
        }
        res |= @as(u32, b & 0x7F) << @as(u5, @intCast(shift));
        if ((b & 0x80) == 0) return res;
        shift += 7;
    }
    err_cnt.* +%= 1;
    return res;
}

fn decodeSleb(buf: []const u8, pos: *usize, err_cnt: *u32) i32 {
    var res: u32 = 0;
    var shift: u32 = 0;
    var b: u8 = 0;
    while (pos.* < buf.len) {
        b = buf[pos.*];
        pos.* += 1;
        if (shift >= 35) {
            err_cnt.* +%= 1;
            return @bitCast(res);
        }
        res |= @as(u32, b & 0x7F) << @as(u5, @intCast(shift));
        shift += 7;
        if ((b & 0x80) == 0) break;
    }
    if (shift < 32 and (b & 0x40) != 0) {
        res |= (@as(u32, 0xFFFF_FFFF) << @as(u5, @intCast(shift)));
    }
    return @bitCast(res);
}

export fn benchmark() u32 {
    var src: [STREAM_CAP]u8 = undefined;
    var rx: [STREAM_CAP]u8 = undefined;
    var seed: u32 = 0x1EB1_2800;
    var hash: u32 = 0x811C_9DC5;
    var errs: u32 = 0;

    for (0..32) |_| {
        var wpos: usize = 0;
        for (0..80) |_| {
            seed = seed *% 1664525 +% 1013904223;
            encodeUleb(&src, &wpos, seed >> 3);
            seed = seed *% 1664525 +% 1013904223;
            const sv: i32 = @as(i32, @bitCast(seed)) >> 5;
            encodeSleb(&src, &wpos, sv);
        }

        @memcpy(rx[0..wpos], src[0..wpos]);

        var rpos: usize = 0;
        while (rpos < wpos) {
            const u = decodeUleb(rx[0..wpos], &rpos, &errs);
            const s = decodeSleb(rx[0..wpos], &rpos, &errs);
            hash = (hash *% 31) ^ u ^ @as(u32, @bitCast(s));
        }
    }
    return hash ^ (errs << 16);
}
