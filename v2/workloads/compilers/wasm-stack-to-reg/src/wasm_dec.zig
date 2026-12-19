const std = @import("std");

pub const ValType = enum(u8) {
    i32 = 0x7F,
    i64 = 0x7E,
    f32 = 0x7D,
    f64 = 0x7C,
};

pub const FuncType = struct {
    params: []const ValType,
    results: []const ValType,
};

pub const BlockType = union(enum) {
    empty,
    val: ValType,
    type_idx: u32,
};

pub const Opcode = enum(u8) {
    @"unreachable" = 0x00,
    nop = 0x01,
    block = 0x02,
    loop = 0x03,
    @"if" = 0x04,
    @"else" = 0x05,
    end = 0x0B,
    br = 0x0C,
    br_if = 0x0D,
    br_table = 0x0E,
    @"return" = 0x0F,
    call = 0x10,
    drop = 0x1A,
    select = 0x1B,
    local_get = 0x20,
    local_set = 0x21,
    local_tee = 0x22,
    i32_load = 0x28,
    i32_store = 0x36,
    i32_const = 0x41,
    i64_const = 0x42,
    i32_eqz = 0x45,
    i32_eq = 0x46,
    i32_lt_s = 0x48,
    i32_gt_s = 0x4A,
    i32_add = 0x6A,
    i32_sub = 0x6B,
    i32_mul = 0x6C,
    i32_and = 0x71,
    i32_or = 0x72,
    i32_xor = 0x73,
    i64_add = 0x7C,
    i64_mul = 0x7E,
    i32_wrap_i64 = 0xA7,
    i64_extend_i32_s = 0xAC,
};

pub const Reader = struct {
    bytes: []const u8,
    pos: usize = 0,

    pub fn eof(self: *const Reader) bool {
        return self.pos >= self.bytes.len;
    }

    pub fn readByte(self: *Reader) !u8 {
        if (self.pos >= self.bytes.len) return error.UnexpectedEof;
        const b = self.bytes[self.pos];
        self.pos += 1;
        return b;
    }

    pub fn readUleb(self: *Reader) !u32 {
        var result: u32 = 0;
        var shift: u5 = 0;
        while (true) {
            const b = try self.readByte();
            result |= @as(u32, b & 0x7F) << shift;
            if ((b & 0x80) == 0) break;
            shift += 7;
        }
        return result;
    }

    pub fn readSleb32(self: *Reader) !i32 {
        var result: u32 = 0;
        var shift: u6 = 0;
        var b: u8 = 0;
        while (true) {
            b = try self.readByte();
            if (shift < 32) {
                result |= @as(u32, b & 0x7F) << @intCast(shift);
            }
            shift += 7;
            if ((b & 0x80) == 0) break;
        }
        if (shift < 32 and (b & 0x40) != 0) {
            result |= (~@as(u32, 0)) << @intCast(shift);
        }
        return @bitCast(result);
    }

    pub fn readSleb64(self: *Reader) !i64 {
        var result: u64 = 0;
        var shift: u7 = 0;
        var b: u8 = 0;
        while (true) {
            b = try self.readByte();
            if (shift < 64) {
                result |= @as(u64, b & 0x7F) << @intCast(shift);
            }
            shift += 7;
            if ((b & 0x80) == 0) break;
        }
        if (shift < 64 and (b & 0x40) != 0) {
            result |= (~@as(u64, 0)) << @intCast(shift);
        }
        return @bitCast(result);
    }

    pub fn readBlockType(self: *Reader) !BlockType {
        const b = try self.readByte();
        if (b == 0x40) return .empty;
        if (b == 0x7F) return .{ .val = .i32 };
        if (b == 0x7E) return .{ .val = .i64 };
        if (b == 0x7D) return .{ .val = .f32 };
        if (b == 0x7C) return .{ .val = .f64 };
        // Multi-value type index encoded as signed LEB32
        self.pos -= 1;
        const idx = try self.readSleb32();
        if (idx < 0) return error.InvalidBlockType;
        return .{ .type_idx = @intCast(idx) };
    }
};

pub const BytecodeEmitter = struct {
    buf: std.ArrayListUnmanaged(u8) = .empty,

    pub fn emitByte(self: *BytecodeEmitter, alloc: std.mem.Allocator, b: u8) !void {
        try self.buf.append(alloc, b);
    }

    pub fn emitOp(self: *BytecodeEmitter, alloc: std.mem.Allocator, op: Opcode) !void {
        try self.emitByte(alloc, @intFromEnum(op));
    }

    pub fn emitUleb(self: *BytecodeEmitter, alloc: std.mem.Allocator, val: u32) !void {
        var v = val;
        while (true) {
            var byte: u8 = @intCast(v & 0x7F);
            v >>= 7;
            if (v != 0) byte |= 0x80;
            try self.emitByte(alloc, byte);
            if (v == 0) break;
        }
    }

    pub fn emitSleb32(self: *BytecodeEmitter, alloc: std.mem.Allocator, val: i32) !void {
        var v = val;
        while (true) {
            var byte: u8 = @intCast(v & 0x7F);
            v >>= 7;
            const done = (v == 0 and (byte & 0x40) == 0) or (v == -1 and (byte & 0x40) != 0);
            if (!done) byte |= 0x80;
            try self.emitByte(alloc, byte);
            if (done) break;
        }
    }

    pub fn emitSleb64(self: *BytecodeEmitter, alloc: std.mem.Allocator, val: i64) !void {
        var v = val;
        while (true) {
            var byte: u8 = @intCast(v & 0x7F);
            v >>= 7;
            const done = (v == 0 and (byte & 0x40) == 0) or (v == -1 and (byte & 0x40) != 0);
            if (!done) byte |= 0x80;
            try self.emitByte(alloc, byte);
            if (done) break;
        }
    }
};
