const std = @import("std");

pub const WireError = error{
    UnexpectedEof,
    Overflow,
    VarintTooLong,
    InvalidBoolean,
    InvalidLength,
    BufferTooSmall,
};

pub inline fn encodeZigZag32(n: i32) u32 {
    const un: u32 = @bitCast(n);
    const shifted: u32 = @bitCast(n >> 31);
    return (un << 1) ^ shifted;
}

pub inline fn decodeZigZag32(u: u32) i32 {
    const half: i32 = @bitCast(u >> 1);
    const mask: i32 = -@as(i32, @intCast(u & 1));
    return half ^ mask;
}

pub inline fn encodeZigZag64(n: i64) u64 {
    const un: u64 = @bitCast(n);
    const shifted: u64 = @bitCast(n >> 63);
    return (un << 1) ^ shifted;
}

pub inline fn decodeZigZag64(u: u64) i64 {
    const half: i64 = @bitCast(u >> 1);
    const mask: i64 = -@as(i64, @intCast(u & 1));
    return half ^ mask;
}

pub const Writer = struct {
    buf: []u8,
    pos: usize = 0,

    pub fn init(buf: []u8) Writer {
        return .{ .buf = buf, .pos = 0 };
    }

    pub fn written(self: *const Writer) []const u8 {
        return self.buf[0..self.pos];
    }

    pub fn writeByte(self: *Writer, b: u8) WireError!void {
        if (self.pos >= self.buf.len) return error.BufferTooSmall;
        self.buf[self.pos] = b;
        self.pos += 1;
    }

    pub fn writeAll(self: *Writer, data: []const u8) WireError!void {
        if (self.pos + data.len > self.buf.len) return error.BufferTooSmall;
        @memcpy(self.buf[self.pos .. self.pos + data.len], data);
        self.pos += data.len;
    }

    pub fn writeUvarint64(self: *Writer, val: u64) WireError!void {
        var v = val;
        while (v >= 0x80) {
            try self.writeByte(@as(u8, @truncate(v & 0x7F)) | 0x80);
            v >>= 7;
        }
        try self.writeByte(@truncate(v));
    }

    pub fn writeInt(self: *Writer, v: i32) WireError!void {
        try self.writeUvarint64(encodeZigZag32(v));
    }

    pub fn writeLong(self: *Writer, v: i64) WireError!void {
        try self.writeUvarint64(encodeZigZag64(v));
    }

    pub fn writeBool(self: *Writer, b: bool) WireError!void {
        try self.writeByte(if (b) 1 else 0);
    }

    pub fn writeFloat(self: *Writer, f: f32) WireError!void {
        if (self.pos + 4 > self.buf.len) return error.BufferTooSmall;
        const bits: u32 = @bitCast(f);
        std.mem.writeInt(u32, self.buf[self.pos..][0..4], bits, .little);
        self.pos += 4;
    }

    pub fn writeDouble(self: *Writer, d: f64) WireError!void {
        if (self.pos + 8 > self.buf.len) return error.BufferTooSmall;
        const bits: u64 = @bitCast(d);
        std.mem.writeInt(u64, self.buf[self.pos..][0..8], bits, .little);
        self.pos += 8;
    }

    pub fn writeBytes(self: *Writer, data: []const u8) WireError!void {
        try self.writeLong(@intCast(data.len));
        try self.writeAll(data);
    }
};

pub const Reader = struct {
    buf: []const u8,
    pos: usize = 0,

    pub fn init(buf: []const u8) Reader {
        return .{ .buf = buf, .pos = 0 };
    }

    pub fn remaining(self: *const Reader) usize {
        return self.buf.len - self.pos;
    }

    pub fn readByte(self: *Reader) WireError!u8 {
        if (self.pos >= self.buf.len) return error.UnexpectedEof;
        const b = self.buf[self.pos];
        self.pos += 1;
        return b;
    }

    pub fn readSlice(self: *Reader, n: usize) WireError![]const u8 {
        if (n > self.buf.len - self.pos) return error.UnexpectedEof;
        const s = self.buf[self.pos .. self.pos + n];
        self.pos += n;
        return s;
    }

    pub fn skip(self: *Reader, n: usize) WireError!void {
        if (n > self.buf.len - self.pos) return error.UnexpectedEof;
        self.pos += n;
    }

    pub fn readUvarint64(self: *Reader) WireError!u64 {
        var result: u64 = 0;
        var shift: u6 = 0;
        var step: usize = 0;
        while (step < 10) : (step += 1) {
            const b = try self.readByte();
            if (step == 9 and b > 1) return error.VarintTooLong;
            result |= @as(u64, b & 0x7F) << shift;
            if ((b & 0x80) == 0) return result;
            shift += 7;
        }
        return error.VarintTooLong;
    }

    pub fn readInt(self: *Reader) WireError!i32 {
        const u = try self.readUvarint64();
        if (u > 0xFFFF_FFFF) return error.Overflow;
        return decodeZigZag32(@truncate(u));
    }

    pub fn readLong(self: *Reader) WireError!i64 {
        const u = try self.readUvarint64();
        return decodeZigZag64(u);
    }

    pub fn readBool(self: *Reader) WireError!bool {
        const b = try self.readByte();
        return switch (b) {
            0 => false,
            1 => true,
            else => error.InvalidBoolean,
        };
    }

    pub fn readFloat(self: *Reader) WireError!f32 {
        const s = try self.readSlice(4);
        const bits = std.mem.readInt(u32, s[0..4], .little);
        return @bitCast(bits);
    }

    pub fn readDouble(self: *Reader) WireError!f64 {
        const s = try self.readSlice(8);
        const bits = std.mem.readInt(u64, s[0..8], .little);
        return @bitCast(bits);
    }

    pub fn readBytes(self: *Reader) WireError![]const u8 {
        const len_i = try self.readLong();
        if (len_i < 0) return error.InvalidLength;
        const len: usize = @intCast(len_i);
        return self.readSlice(len);
    }

    /// Reads an Avro block count header. If negative, also reads the block byte-size.
    pub fn readBlockHeader(self: *Reader) WireError!struct { count: usize, byte_size: ?usize } {
        const raw = try self.readLong();
        if (raw == 0) return .{ .count = 0, .byte_size = null };
        if (raw < 0) {
            const abs_cnt: usize = @intCast(-raw);
            const bsz = try self.readLong();
            if (bsz < 0) return error.InvalidLength;
            return .{ .count = abs_cnt, .byte_size = @intCast(bsz) };
        }
        return .{ .count = @intCast(raw), .byte_size = null };
    }
};
