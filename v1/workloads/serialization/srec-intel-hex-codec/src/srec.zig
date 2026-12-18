const hu = @import("hex_util.zig");

fn writeSRecord(w: *hu.TextWriter, rec_num: u8, addr_bytes: usize, addr: u32, payload: []const u8) void {
    const count: u8 = @intCast(addr_bytes + payload.len + 1);
    var sum: u8 = count;

    w.writeByte('S');
    w.writeByte('0' + rec_num);
    w.writeHexByte(count);

    switch (addr_bytes) {
        2 => {
            const a16: u16 = @truncate(addr);
            w.writeHexU16(a16);
            sum +%= @as(u8, @truncate(a16 >> 8)) +% @as(u8, @truncate(a16));
        },
        3 => {
            w.writeHexU24(addr);
            sum +%= @as(u8, @truncate(addr >> 16)) +% @as(u8, @truncate(addr >> 8)) +% @as(u8, @truncate(addr));
        },
        4 => {
            w.writeHexU32(addr);
            sum +%= @as(u8, @truncate(addr >> 24)) +% @as(u8, @truncate(addr >> 16)) +%
                @as(u8, @truncate(addr >> 8)) +% @as(u8, @truncate(addr));
        },
        else => unreachable,
    }

    for (payload) |b| {
        w.writeHexByte(b);
        sum +%= b;
    }

    const chk: u8 = ~sum;
    w.writeHexByte(chk);
    w.writeByte('\n');
}

pub fn encode(img: *const hu.FirmwareImage, header_name: []const u8, out: []u8, record_width: usize) ?[]const u8 {
    var w = hu.TextWriter{ .buf = out };
    writeSRecord(&w, 0, 2, 0, header_name);

    var max_addr: u32 = if (img.has_entry) img.entry_addr else 0;
    for (0..img.seg_count) |si| {
        const seg = img.segments[si];
        if (seg.len > 0) {
            const end_addr = seg.addr + @as(u32, @intCast(seg.len - 1));
            if (end_addr > max_addr) max_addr = end_addr;
        }
    }

    const data_rec: u8 = if (max_addr <= 0xFFFF) 1 else if (max_addr <= 0xFF_FFFF) 2 else 3;
    const addr_bytes: usize = @as(usize, data_rec) + 1;

    var rec_count: u32 = 0;
    for (0..img.seg_count) |si| {
        const seg = img.segments[si];
        const data = img.segSlice(si);
        var pos: usize = 0;
        while (pos < data.len) {
            const rem = data.len - pos;
            const chunk = if (rem < record_width) rem else record_width;
            const addr = seg.addr + @as(u32, @intCast(pos));
            writeSRecord(&w, data_rec, addr_bytes, addr, data[pos .. pos + chunk]);
            rec_count += 1;
            pos += chunk;
        }
    }

    if (rec_count <= 0xFFFF) {
        writeSRecord(&w, 5, 2, rec_count, &[_]u8{});
    } else {
        writeSRecord(&w, 6, 3, rec_count, &[_]u8{});
    }

    const term_rec: u8 = switch (data_rec) {
        1 => 9,
        2 => 8,
        else => 7,
    };
    const start_addr = if (img.has_entry) img.entry_addr else 0;
    writeSRecord(&w, term_rec, addr_bytes, start_addr, &[_]u8{});

    if (w.err) return null;
    return w.written();
}

pub fn decode(text: []const u8, img: *hu.FirmwareImage) bool {
    img.reset();
    var data_records: u32 = 0;
    var expected_count: ?u32 = null;
    var saw_term = false;
    var line_buf: [260]u8 = undefined;

    var i: usize = 0;
    while (i < text.len) {
        while (i < text.len and (text[i] == '\r' or text[i] == '\n' or text[i] == ' ' or text[i] == '\t')) {
            i += 1;
        }
        if (i >= text.len) break;
        if (saw_term) return false;

        var end = i;
        while (end < text.len and text[end] != '\r' and text[end] != '\n') {
            end += 1;
        }
        const line = text[i..end];
        i = end;

        if (line.len < 10 or line[0] != 'S') return false;
        if (line[1] < '0' or line[1] > '9') return false;
        const rtype: u8 = line[1] - '0';
        if ((line.len & 1) != 0) return false;

        const count = hu.decodeHexByte(line[2], line[3]) orelse return false;
        if (line.len != 4 + @as(usize, count) * 2) return false;

        const addr_bytes: usize = switch (rtype) {
            0, 1, 5, 9 => 2,
            2, 6, 8 => 3,
            3, 7 => 4,
            4 => return false,
            else => return false,
        };
        if (@as(usize, count) < addr_bytes + 1) return false;

        var sum: u8 = count;
        var addr: u32 = 0;
        for (0..addr_bytes) |ai| {
            const off = 4 + ai * 2;
            const b = hu.decodeHexByte(line[off], line[off + 1]) orelse return false;
            addr = (addr << 8) | @as(u32, b);
            sum +%= b;
        }

        const data_len: usize = @as(usize, count) - addr_bytes - 1;
        const data_start: usize = 4 + addr_bytes * 2;
        for (0..data_len) |di| {
            const off = data_start + di * 2;
            const b = hu.decodeHexByte(line[off], line[off + 1]) orelse return false;
            line_buf[di] = b;
            sum +%= b;
        }

        const chk_off = data_start + data_len * 2;
        const chk = hu.decodeHexByte(line[chk_off], line[chk_off + 1]) orelse return false;
        if ((sum +% chk) != 0xFF) return false;

        switch (rtype) {
            0 => {},
            1, 2, 3 => {
                if (!img.appendBytes(addr, line_buf[0..data_len])) return false;
                data_records += 1;
            },
            5, 6 => {
                if (data_len != 0) return false;
                expected_count = addr;
            },
            7, 8, 9 => {
                if (data_len != 0) return false;
                if (addr != 0) {
                    img.entry_addr = addr;
                    img.has_entry = true;
                }
                saw_term = true;
            },
            else => return false,
        }
    }

    if (!saw_term) return false;
    if (expected_count) |exp| {
        if (exp != data_records) return false;
    }
    return true;
}
