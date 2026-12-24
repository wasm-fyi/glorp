// BitTorrent bencode parser for integers, byte strings, nested lists, and dicts.

const BUF_SIZE = 1024;

fn writeDec(buf: []u8, pos: *usize, val_in: i32) void {
    var v = val_in;
    if (v < 0) {
        buf[pos.*] = '-';
        pos.* += 1;
        v = -%v;
    }
    var tmp: [12]u8 = undefined;
    var n: usize = 0;
    var u: u32 = @bitCast(v);
    if (u == 0) {
        buf[pos.*] = '0';
        pos.* += 1;
        return;
    }
    while (u > 0) {
        tmp[n] = @intCast('0' + (u % 10));
        n += 1;
        u /= 10;
    }
    while (n > 0) {
        n -= 1;
        buf[pos.*] = tmp[n];
        pos.* += 1;
    }
}

fn parseBencode(buf: []const u8, pos: *usize, end: usize) i32 {
    if (pos.* >= end) return 0;
    const ch = buf[pos.*];
    if (ch == 'i') {
        pos.* += 1;
        var neg = false;
        if (pos.* < end and buf[pos.*] == '-') {
            neg = true;
            pos.* += 1;
        }
        var v: i32 = 0;
        while (pos.* < end and buf[pos.*] != 'e') {
            v = v *% 10 +% @as(i32, @intCast(buf[pos.*] - '0'));
            pos.* += 1;
        }
        if (pos.* < end) pos.* += 1;
        return if (neg) -%v else v;
    } else if (ch == 'l' or ch == 'd') {
        pos.* += 1;
        var sum: i32 = 0;
        while (pos.* < end and buf[pos.*] != 'e') {
            sum = sum *% 3 +% parseBencode(buf, pos, end);
        }
        if (pos.* < end) pos.* += 1;
        return sum;
    } else if (ch >= '0' and ch <= '9') {
        var slen: usize = 0;
        while (pos.* < end and buf[pos.*] != ':') {
            slen = slen * 10 + (buf[pos.*] - '0');
            pos.* += 1;
        }
        if (pos.* < end) pos.* += 1;
        var sh: i32 = @intCast(slen);
        const stop = if (pos.* + slen <= end) pos.* + slen else end;
        while (pos.* < stop) {
            sh = sh *% 31 +% @as(i32, @intCast(buf[pos.*]));
            pos.* += 1;
        }
        return sh;
    }
    pos.* += 1;
    return 0;
}

export fn benchmark() u32 {
    var gen: [BUF_SIZE]u8 = undefined;
    var wire: [BUF_SIZE]u8 = undefined;
    var seed: u32 = 0xBE4C_0DE1;
    var acc: u32 = 0x517C_C1B7;

    for (0..48) |_| {
        var p: usize = 0;
        gen[p] = 'd';
        p += 1;
        for (0..8) |k| {
            gen[p] = '2';
            gen[p + 1] = ':';
            gen[p + 2] = 'k';
            gen[p + 3] = @intCast('0' + k);
            p += 4;
            gen[p] = 'l';
            p += 1;
            for (0..4) |_| {
                seed = seed *% 1664525 +% 1013904223;
                const val: i32 = @as(i32, @intCast((seed >> 16) & 1023)) -% 400;
                gen[p] = 'i';
                p += 1;
                writeDec(&gen, &p, val);
                gen[p] = 'e';
                p += 1;
            }
            gen[p] = 'e';
            p += 1;
        }
        gen[p] = 'e';
        p += 1;

        @memcpy(wire[0..p], gen[0..p]);
        var rpos: usize = 0;
        const parsed = parseBencode(wire[0..p], &rpos, p);
        acc = (acc *% 16777619) ^ @as(u32, @bitCast(parsed)) ^ @as(u32, @intCast(rpos));
    }
    return acc;
}
