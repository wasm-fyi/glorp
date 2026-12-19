const std = @import("std");

pub const Reader = struct {
    data: []const u8,
    pos: usize = 0,

    pub fn init(data: []const u8) Reader {
        return .{ .data = data, .pos = 0 };
    }

    pub fn remaining(self: *const Reader) usize {
        return self.data.len - self.pos;
    }

    pub fn readByte(self: *Reader) !u8 {
        if (self.pos >= self.data.len) return error.UnexpectedEof;
        const b = self.data[self.pos];
        self.pos += 1;
        return b;
    }

    pub fn readBytes(self: *Reader, n: usize) ![]const u8 {
        if (self.pos + n > self.data.len) return error.UnexpectedEof;
        const s = self.data[self.pos .. self.pos + n];
        self.pos += n;
        return s;
    }

    pub fn readU32(self: *Reader) !u32 {
        var result: u32 = 0;
        var shift: u5 = 0;
        while (true) {
            const b = try self.readByte();
            result |= @as(u32, b & 0x7f) << shift;
            if ((b & 0x80) == 0) return result;
            if (shift >= 28) return error.LebOverflow;
            shift += 7;
        }
    }

    pub fn readI32(self: *Reader) !i32 {
        var result: i32 = 0;
        var shift: u5 = 0;
        var b: u8 = 0;
        while (true) {
            b = try self.readByte();
            result |= @as(i32, @intCast(b & 0x7f)) << shift;
            shift +|= 7;
            if ((b & 0x80) == 0) break;
        }
        if (shift < 32 and (b & 0x40) != 0) {
            result |= @as(i32, -1) << shift;
        }
        return result;
    }

    pub fn readI64(self: *Reader) !i64 {
        var result: i64 = 0;
        var shift: u6 = 0;
        var b: u8 = 0;
        while (true) {
            b = try self.readByte();
            result |= @as(i64, @intCast(b & 0x7f)) << shift;
            shift +|= 7;
            if ((b & 0x80) == 0) break;
        }
        if (shift < 64 and (b & 0x40) != 0) {
            result |= @as(i64, -1) << shift;
        }
        return result;
    }

    pub fn readF32(self: *Reader) !f32 {
        const bytes = try self.readBytes(4);
        const bits = std.mem.readInt(u32, bytes[0..4], .little);
        return @bitCast(bits);
    }

    pub fn readV128(self: *Reader) ![16]u8 {
        const bytes = try self.readBytes(16);
        var out: [16]u8 = undefined;
        @memcpy(&out, bytes);
        return out;
    }
};

pub const Writer = struct {
    alloc: std.mem.Allocator,
    buf: std.ArrayListUnmanaged(u8) = .empty,

    pub fn init(alloc: std.mem.Allocator) Writer {
        return .{ .alloc = alloc, .buf = .empty };
    }

    pub fn writeByte(self: *Writer, b: u8) !void {
        try self.buf.append(self.alloc, b);
    }

    pub fn writeBytes(self: *Writer, bytes: []const u8) !void {
        try self.buf.appendSlice(self.alloc, bytes);
    }

    pub fn writeU32(self: *Writer, val: u32) !void {
        var v = val;
        while (true) {
            var b: u8 = @intCast(v & 0x7f);
            v >>= 7;
            if (v != 0) b |= 0x80;
            try self.writeByte(b);
            if (v == 0) break;
        }
    }

    pub fn writeI32(self: *Writer, val: i32) !void {
        var v = val;
        while (true) {
            const b: u8 = @intCast(@as(u32, @bitCast(v)) & 0x7f);
            v >>= 7;
            const done = (v == 0 and (b & 0x40) == 0) or (v == -1 and (b & 0x40) != 0);
            try self.writeByte(if (done) b else (b | 0x80));
            if (done) break;
        }
    }

    pub fn writeI64(self: *Writer, val: i64) !void {
        var v = val;
        while (true) {
            const b: u8 = @intCast(@as(u64, @bitCast(v)) & 0x7f);
            v >>= 7;
            const done = (v == 0 and (b & 0x40) == 0) or (v == -1 and (b & 0x40) != 0);
            try self.writeByte(if (done) b else (b | 0x80));
            if (done) break;
        }
    }

    pub fn writeF32(self: *Writer, val: f32) !void {
        var tmp: [4]u8 = undefined;
        std.mem.writeInt(u32, &tmp, @bitCast(val), .little);
        try self.writeBytes(&tmp);
    }

    pub fn writeV128(self: *Writer, bytes: [16]u8) !void {
        try self.writeBytes(&bytes);
    }

    pub fn writeSection(self: *Writer, section_id: u8, payload: []const u8) !void {
        if (payload.len == 0) return;
        try self.writeByte(section_id);
        try self.writeU32(@intCast(payload.len));
        try self.writeBytes(payload);
    }
};
