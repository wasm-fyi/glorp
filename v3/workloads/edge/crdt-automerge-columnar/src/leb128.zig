const std = @import("std");

pub const CodecError = error{
    UnexpectedEof,
    VarintOverflow,
    InvalidMagic,
    ChecksumMismatch,
    CorruptColumn,
    OutOfMemory,
};

pub const ByteWriter = struct {
    buf: std.ArrayList(u8),
    alloc: std.mem.Allocator,

    pub fn init(alloc: std.mem.Allocator) ByteWriter {
        return .{ .buf = std.ArrayList(u8).empty, .alloc = alloc };
    }

    pub fn writeByte(self: *ByteWriter, b: u8) !void {
        try self.buf.append(self.alloc, b);
    }

    pub fn writeSlice(self: *ByteWriter, data: []const u8) !void {
        try self.buf.appendSlice(self.alloc, data);
    }

    pub fn writeUleb128(self: *ByteWriter, value: u64) !void {
        var v = value;
        while (true) {
            var byte: u8 = @intCast(v & 0x7F);
            v >>= 7;
            if (v != 0) byte |= 0x80;
            try self.buf.append(self.alloc, byte);
            if (v == 0) break;
        }
    }

    pub fn writeSleb128(self: *ByteWriter, value: i64) !void {
        var v = value;
        while (true) {
            var byte: u8 = @intCast(@as(u64, @bitCast(v)) & 0x7F);
            v >>= 7;
            const sign_bit = (byte & 0x40) != 0;
            const done = (v == 0 and !sign_bit) or (v == -1 and sign_bit);
            if (!done) byte |= 0x80;
            try self.buf.append(self.alloc, byte);
            if (done) break;
        }
    }

    pub fn writeU32Le(self: *ByteWriter, v: u32) !void {
        var tmp: [4]u8 = undefined;
        std.mem.writeInt(u32, &tmp, v, .little);
        try self.buf.appendSlice(self.alloc, &tmp);
    }

    pub fn writeI64Le(self: *ByteWriter, v: i64) !void {
        var tmp: [8]u8 = undefined;
        std.mem.writeInt(i64, &tmp, v, .little);
        try self.buf.appendSlice(self.alloc, &tmp);
    }

    pub fn writeU64Le(self: *ByteWriter, v: u64) !void {
        var tmp: [8]u8 = undefined;
        std.mem.writeInt(u64, &tmp, v, .little);
        try self.buf.appendSlice(self.alloc, &tmp);
    }

    pub fn slice(self: *const ByteWriter) []const u8 {
        return self.buf.items;
    }
};

pub const ByteReader = struct {
    data: []const u8,
    pos: usize,

    pub fn init(data: []const u8) ByteReader {
        return .{ .data = data, .pos = 0 };
    }

    pub fn remaining(self: *const ByteReader) usize {
        return self.data.len - self.pos;
    }

    pub fn readByte(self: *ByteReader) CodecError!u8 {
        if (self.pos >= self.data.len) return CodecError.UnexpectedEof;
        const b = self.data[self.pos];
        self.pos += 1;
        return b;
    }

    pub fn readSlice(self: *ByteReader, len: usize) CodecError![]const u8 {
        if (self.pos + len > self.data.len) return CodecError.UnexpectedEof;
        const s = self.data[self.pos .. self.pos + len];
        self.pos += len;
        return s;
    }

    pub fn readUleb128(self: *ByteReader) CodecError!u64 {
        var result: u64 = 0;
        var shift: u6 = 0;
        var count: u32 = 0;
        while (true) {
            const b = try self.readByte();
            result |= (@as(u64, b & 0x7F) << shift);
            if ((b & 0x80) == 0) return result;
            count += 1;
            if (count >= 10) return CodecError.VarintOverflow;
            shift +%= 7;
        }
    }

    pub fn readSleb128(self: *ByteReader) CodecError!i64 {
        var result: u64 = 0;
        var shift: u6 = 0;
        var count: u32 = 0;
        while (true) {
            const b = try self.readByte();
            result |= (@as(u64, b & 0x7F) << shift);
            shift +%= 7;
            count += 1;
            if ((b & 0x80) == 0) {
                if (count < 10 and (b & 0x40) != 0) {
                    const mask: u64 = (~@as(u64, 0)) << shift;
                    result |= mask;
                }
                return @bitCast(result);
            }
            if (count >= 10) return CodecError.VarintOverflow;
        }
    }
};
