const hu = @import("hex_util.zig");

fn writeRecord(w: *hu.TextWriter, rec_type: u8, addr16: u16, payload: []const u8) void {
    const count: u8 = @intCast(payload.len);
    var sum: u8 = count +% @as(u8, @truncate(addr16 >> 8)) +% @as(u8, @truncate(addr16)) +% rec_type;
    w.writeByte(':');
    w.writeHexByte(count);
    w.writeHexU16(addr16);
    w.writeHexByte(rec_type);
    for (payload) |b| {
        w.writeHexByte(b);
        sum +%= b;
    }
    const chk: u8 = 0 -% sum;
    w.writeHexByte(chk);
    w.writeByte('\n');
}

pub fn encode(img: *const hu.FirmwareImage, out: []u8, record_width: usize) ?[]const u8 {
    var w = hu.TextWriter{ .buf = out };
    var cur_upper: ?u16 = null;

    for (0..img.seg_count) |si| {
        const seg = img.segments[si];
        const data = img.segSlice(si);
        var pos: usize = 0;

        while (pos < data.len) {
            const addr: u32 = seg.addr + @as(u32, @intCast(pos));
            const upper: u16 = @truncate(addr >> 16);
            const lower: u16 = @truncate(addr & 0xFFFF);

            if (cur_upper == null or cur_upper.? != upper) {
                const ext = [2]u8{ @truncate(upper >> 8), @truncate(upper) };
                writeRecord(&w, 0x04, 0, &ext);
                cur_upper = upper;
            }

            // Do not cross a 64 KiB boundary inside one Intel HEX data record
            const rem_in_page: usize = 0x10000 - @as(usize, lower);
            const rem_in_seg: usize = data.len - pos;
            var chunk = if (rem_in_seg < record_width) rem_in_seg else record_width;
            if (chunk > rem_in_page) chunk = rem_in_page;

            writeRecord(&w, 0x00, lower, data[pos .. pos + chunk]);
            pos += chunk;
        }
    }

    if (img.has_entry) {
        const e = img.entry_addr;
        const start_bytes = [4]u8{
            @truncate(e >> 24),
            @truncate(e >> 16),
            @truncate(e >> 8),
            @truncate(e),
        };
        writeRecord(&w, 0x05, 0, &start_bytes);
    }

    writeRecord(&w, 0x01, 0, &[_]u8{});
    if (w.err) return null;
    return w.written();
}

pub fn decode(text: []const u8, img: *hu.FirmwareImage) bool {
    img.reset();
    var upper_linear: u32 = 0;
    var seg_base: u32 = 0;
    var saw_eof = false;
    var line_buf: [260]u8 = undefined;

    var i: usize = 0;
    while (i < text.len) {
        while (i < text.len and (text[i] == '\r' or text[i] == '\n' or text[i] == ' ' or text[i] == '\t')) {
            i += 1;
        }
        if (i >= text.len) break;
        if (saw_eof) return false;

        var end = i;
        while (end < text.len and text[end] != '\r' and text[end] != '\n') {
            end += 1;
        }
        const line = text[i..end];
        i = end;

        if (line.len < 11 or line[0] != ':') return false;
        if (((line.len - 1) & 1) != 0) return false;

        const byte_len = hu.decodeHexByte(line[1], line[2]) orelse return false;
        if (line.len != 1 + (@as(usize, byte_len) + 5) * 2) return false;

        var sum: u8 = byte_len;
        const addr_hi = hu.decodeHexByte(line[3], line[4]) orelse return false;
        const addr_lo = hu.decodeHexByte(line[5], line[6]) orelse return false;
        const rec_type = hu.decodeHexByte(line[7], line[8]) orelse return false;
        sum +%= addr_hi +% addr_lo +% rec_type;

        for (0..byte_len) |bi| {
            const off = 9 + bi * 2;
            const b = hu.decodeHexByte(line[off], line[off + 1]) orelse return false;
            line_buf[bi] = b;
            sum +%= b;
        }

        const chk_off = 9 + @as(usize, byte_len) * 2;
        const chk = hu.decodeHexByte(line[chk_off], line[chk_off + 1]) orelse return false;
        if ((sum +% chk) != 0) return false;

        const addr16: u32 = (@as(u32, addr_hi) << 8) | @as(u32, addr_lo);
        switch (rec_type) {
            0x00 => {
                const full_addr = upper_linear +% seg_base +% addr16;
                if (!img.appendBytes(full_addr, line_buf[0..byte_len])) return false;
            },
            0x01 => {
                if (byte_len != 0) return false;
                saw_eof = true;
            },
            0x02 => {
                if (byte_len != 2 or addr16 != 0) return false;
                seg_base = ((@as(u32, line_buf[0]) << 8) | @as(u32, line_buf[1])) << 4;
                upper_linear = 0;
            },
            0x03 => {
                if (byte_len != 4) return false;
                const cs = (@as(u32, line_buf[0]) << 8) | @as(u32, line_buf[1]);
                const ip = (@as(u32, line_buf[2]) << 8) | @as(u32, line_buf[3]);
                img.entry_addr = (cs << 4) +% ip;
                img.has_entry = true;
            },
            0x04 => {
                if (byte_len != 2 or addr16 != 0) return false;
                upper_linear = ((@as(u32, line_buf[0]) << 8) | @as(u32, line_buf[1])) << 16;
                seg_base = 0;
            },
            0x05 => {
                if (byte_len != 4 or addr16 != 0) return false;
                img.entry_addr = (@as(u32, line_buf[0]) << 24) |
                    (@as(u32, line_buf[1]) << 16) |
                    (@as(u32, line_buf[2]) << 8) |
                    @as(u32, line_buf[3]);
                img.has_entry = true;
            },
            else => return false,
        }
    }

    return saw_eof;
}
