const std = @import("std");

pub const WireError = error{
    UnexpectedEof,
    VarIntOverflow,
    InvalidFrameMagic,
    ChecksumMismatch,
    OutOfMemory,
};

pub const WireWriter = struct {
    gpa: std.mem.Allocator,
    buf: std.ArrayListUnmanaged(u8) = .empty,

    pub fn init(gpa: std.mem.Allocator) WireWriter {
        return .{ .gpa = gpa };
    }

    pub fn items(self: *const WireWriter) []const u8 {
        return self.buf.items;
    }

    pub fn writeU8(self: *WireWriter, v: u8) !void {
        try self.buf.append(self.gpa, v);
    }

    pub fn writeU16(self: *WireWriter, v: u16) !void {
        var b: [2]u8 = undefined;
        std.mem.writeInt(u16, &b, v, .little);
        try self.buf.appendSlice(self.gpa, &b);
    }

    pub fn writeU32(self: *WireWriter, v: u32) !void {
        var b: [4]u8 = undefined;
        std.mem.writeInt(u32, &b, v, .little);
        try self.buf.appendSlice(self.gpa, &b);
    }

    pub fn writeI32(self: *WireWriter, v: i32) !void {
        var b: [4]u8 = undefined;
        std.mem.writeInt(i32, &b, v, .little);
        try self.buf.appendSlice(self.gpa, &b);
    }

    pub fn writeU64(self: *WireWriter, v: u64) !void {
        var b: [8]u8 = undefined;
        std.mem.writeInt(u64, &b, v, .little);
        try self.buf.appendSlice(self.gpa, &b);
    }

    pub fn writeI64(self: *WireWriter, v: i64) !void {
        var b: [8]u8 = undefined;
        std.mem.writeInt(i64, &b, v, .little);
        try self.buf.appendSlice(self.gpa, &b);
    }

    pub fn writeF64(self: *WireWriter, v: f64) !void {
        try self.writeU64(@bitCast(v));
    }

    pub fn writeBytes(self: *WireWriter, b: []const u8) !void {
        try self.buf.appendSlice(self.gpa, b);
    }

    pub fn writeVarUInt(self: *WireWriter, val: u64) !void {
        var v = val;
        while (true) {
            const byte: u8 = @intCast(v & 0x7F);
            v >>= 7;
            if (v == 0) {
                try self.writeU8(byte);
                return;
            }
            try self.writeU8(byte | 0x80);
        }
    }

    pub fn writeStr(self: *WireWriter, s: []const u8) !void {
        try self.writeVarUInt(@intCast(s.len));
        try self.writeBytes(s);
    }
};

pub const WireReader = struct {
    data: []const u8,
    pos: usize = 0,

    pub fn init(data: []const u8) WireReader {
        return .{ .data = data, .pos = 0 };
    }

    pub fn remaining(self: *const WireReader) usize {
        return self.data.len - self.pos;
    }

    pub fn readU8(self: *WireReader) WireError!u8 {
        if (self.pos >= self.data.len) return error.UnexpectedEof;
        const v = self.data[self.pos];
        self.pos += 1;
        return v;
    }

    pub fn readU16(self: *WireReader) WireError!u16 {
        const s = try self.readSlice(2);
        return std.mem.readInt(u16, s[0..2], .little);
    }

    pub fn readU32(self: *WireReader) WireError!u32 {
        const s = try self.readSlice(4);
        return std.mem.readInt(u32, s[0..4], .little);
    }

    pub fn readI32(self: *WireReader) WireError!i32 {
        const s = try self.readSlice(4);
        return std.mem.readInt(i32, s[0..4], .little);
    }

    pub fn readU64(self: *WireReader) WireError!u64 {
        const s = try self.readSlice(8);
        return std.mem.readInt(u64, s[0..8], .little);
    }

    pub fn readI64(self: *WireReader) WireError!i64 {
        const s = try self.readSlice(8);
        return std.mem.readInt(i64, s[0..8], .little);
    }

    pub fn readF64(self: *WireReader) WireError!f64 {
        return @bitCast(try self.readU64());
    }

    pub fn readSlice(self: *WireReader, n: usize) WireError![]const u8 {
        if (self.pos + n > self.data.len) return error.UnexpectedEof;
        const s = self.data[self.pos .. self.pos + n];
        self.pos += n;
        return s;
    }

    pub fn readVarUInt(self: *WireReader) WireError!u64 {
        var res: u64 = 0;
        var shift: u6 = 0;
        var i: usize = 0;
        while (i < 10) : (i += 1) {
            const b = try self.readU8();
            if (i == 9 and b > 1) return error.VarIntOverflow;
            res |= @as(u64, b & 0x7F) << shift;
            if ((b & 0x80) == 0) return res;
            shift +%= 7;
        }
        return error.VarIntOverflow;
    }

    pub fn readStr(self: *WireReader) WireError![]const u8 {
        const len: usize = @intCast(try self.readVarUInt());
        return try self.readSlice(len);
    }
};
