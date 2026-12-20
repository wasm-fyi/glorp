pub const Segment = struct {
    addr: u32,
    offset: usize,
    len: usize,
};

pub const MAX_SEGMENTS = 16;

pub const FirmwareImage = struct {
    segments: [MAX_SEGMENTS]Segment = undefined,
    seg_count: usize = 0,
    data: []u8,
    data_used: usize = 0,
    entry_addr: u32 = 0,
    has_entry: bool = false,

    pub fn init(backing: []u8) FirmwareImage {
        return .{
            .data = backing,
            .seg_count = 0,
            .data_used = 0,
            .entry_addr = 0,
            .has_entry = false,
        };
    }

    pub fn reset(self: *FirmwareImage) void {
        self.seg_count = 0;
        self.data_used = 0;
        self.entry_addr = 0;
        self.has_entry = false;
    }

    pub fn appendBytes(self: *FirmwareImage, addr: u32, bytes: []const u8) bool {
        if (self.data_used + bytes.len > self.data.len) return false;
        const dst_off = self.data_used;
        for (bytes, 0..) |b, i| {
            self.data[dst_off + i] = b;
        }
        self.data_used += bytes.len;

        if (self.seg_count > 0) {
            const last = &self.segments[self.seg_count - 1];
            if (last.addr + @as(u32, @intCast(last.len)) == addr) {
                last.len += bytes.len;
                return true;
            }
        }
        if (self.seg_count >= MAX_SEGMENTS) return false;
        self.segments[self.seg_count] = .{
            .addr = addr,
            .offset = dst_off,
            .len = bytes.len,
        };
        self.seg_count += 1;
        return true;
    }

    pub fn segSlice(self: *const FirmwareImage, idx: usize) []const u8 {
        const seg = self.segments[idx];
        return self.data[seg.offset .. seg.offset + seg.len];
    }

    pub fn eql(self: *const FirmwareImage, other: *const FirmwareImage) bool {
        if (self.seg_count != other.seg_count) return false;
        if (self.has_entry != other.has_entry) return false;
        if (self.has_entry and self.entry_addr != other.entry_addr) return false;
        for (0..self.seg_count) |i| {
            const a = self.segments[i];
            const b = other.segments[i];
            if (a.addr != b.addr or a.len != b.len) return false;
            const sa = self.segSlice(i);
            const sb = other.segSlice(i);
            for (sa, sb) |x, y| {
                if (x != y) return false;
            }
        }
        return true;
    }
};

const HEX_CHARS = "0123456789ABCDEF";

pub fn nibble(c: u8) ?u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'A'...'F' => c - 'A' + 10,
        'a'...'f' => c - 'a' + 10,
        else => null,
    };
}

pub fn decodeHexByte(hi: u8, lo: u8) ?u8 {
    const h = nibble(hi) orelse return null;
    const l = nibble(lo) orelse return null;
    return (h << 4) | l;
}

pub const TextWriter = struct {
    buf: []u8,
    pos: usize = 0,
    err: bool = false,

    pub fn writeByte(self: *TextWriter, b: u8) void {
        if (self.err or self.pos >= self.buf.len) {
            self.err = true;
            return;
        }
        self.buf[self.pos] = b;
        self.pos += 1;
    }

    pub fn writeSlice(self: *TextWriter, s: []const u8) void {
        if (self.err or self.pos + s.len > self.buf.len) {
            self.err = true;
            return;
        }
        for (s, 0..) |b, i| {
            self.buf[self.pos + i] = b;
        }
        self.pos += s.len;
    }

    pub fn writeHexByte(self: *TextWriter, b: u8) void {
        self.writeByte(HEX_CHARS[b >> 4]);
        self.writeByte(HEX_CHARS[b & 0x0F]);
    }

    pub fn writeHexU16(self: *TextWriter, v: u16) void {
        self.writeHexByte(@truncate(v >> 8));
        self.writeHexByte(@truncate(v));
    }

    pub fn writeHexU24(self: *TextWriter, v: u32) void {
        self.writeHexByte(@truncate(v >> 16));
        self.writeHexByte(@truncate(v >> 8));
        self.writeHexByte(@truncate(v));
    }

    pub fn writeHexU32(self: *TextWriter, v: u32) void {
        self.writeHexByte(@truncate(v >> 24));
        self.writeHexByte(@truncate(v >> 16));
        self.writeHexByte(@truncate(v >> 8));
        self.writeHexByte(@truncate(v));
    }

    pub fn written(self: *const TextWriter) []const u8 {
        return self.buf[0..self.pos];
    }
};
