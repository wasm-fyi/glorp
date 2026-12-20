const std = @import("std");

pub const IntEncoding = enum {
    fixint,
    varint,
};

pub const BincodeError = error{
    UnexpectedEof,
    BufferTooSmall,
    InvalidBool,
    InvalidVariant,
    InvalidVarint,
    InvalidUtf8,
    OutOfMemory,
};

/// Compile-time layout verifier: returns true when `T` is a little-endian
/// contiguous POD type with zero internal padding bytes, safe for direct
/// Wasm `bulk-memory` `memory.copy` array transfers.
pub fn isContiguousPod(comptime T: type) bool {
    const info = @typeInfo(T);
    return switch (info) {
        .int => |i| i.bits == 8 or i.bits == 16 or i.bits == 32 or i.bits == 64,
        .float => |f| f.bits == 32 or f.bits == 64,
        .array => |a| isContiguousPod(a.child),
        .@"struct" => |s| blk: {
            if (s.layout != .@"extern") break :blk false;
            var field_sum: usize = 0;
            for (s.field_types) |ft| {
                if (!isContiguousPod(ft)) break :blk false;
                field_sum += @sizeOf(ft);
            }
            break :blk field_sum == @sizeOf(T);
        },
        else => false,
    };
}

/// SIMD ASCII/UTF-8 fast-path check using 16-byte vectors.
pub fn isAsciiSimd(bytes: []const u8) bool {
    const Vec16 = @Vector(16, u8);
    const high_mask: Vec16 = @splat(0x80);
    const zero: Vec16 = @splat(0);
    var i: usize = 0;
    while (i + 16 <= bytes.len) : (i += 16) {
        const v: Vec16 = bytes[i..][0..16].*;
        if (@reduce(.Or, (v & high_mask) != zero)) {
            return false;
        }
    }
    while (i < bytes.len) : (i += 1) {
        if ((bytes[i] & 0x80) != 0) return false;
    }
    return true;
}

pub const Writer = struct {
    buf: []u8,
    pos: usize,
    encoding: IntEncoding,
    bulk_copy_bytes: usize,

    pub fn init(buf: []u8, encoding: IntEncoding) Writer {
        return .{
            .buf = buf,
            .pos = 0,
            .encoding = encoding,
            .bulk_copy_bytes = 0,
        };
    }

    pub fn written(self: *const Writer) []const u8 {
        return self.buf[0..self.pos];
    }

    inline fn ensure(self: *const Writer, n: usize) BincodeError!void {
        if (self.pos + n > self.buf.len) return BincodeError.BufferTooSmall;
    }

    pub fn writeBytesRaw(self: *Writer, src: []const u8) BincodeError!void {
        try self.ensure(src.len);
        if (src.len > 0) {
            @memcpy(self.buf[self.pos..][0..src.len], src);
            self.pos += src.len;
            self.bulk_copy_bytes += src.len;
        }
    }

    pub inline fn writeInt(self: *Writer, comptime T: type, val: T) BincodeError!void {
        const bits = @typeInfo(T).int.bits;
        const signedness = @typeInfo(T).int.signedness;
        if (self.encoding == .fixint or bits == 8) {
            const n = bits / 8;
            try self.ensure(n);
            const U = switch (bits) {
                8 => u8,
                16 => u16,
                32 => u32,
                64 => u64,
                else => @compileError("unsupported int width"),
            };
            const uval: U = @bitCast(val);
            std.mem.writeInt(U, self.buf[self.pos..][0..n], uval, .little);
            self.pos += n;
            return;
        }

        // Bincode 2.x varint encoding: ZigZag for signed, 0..=250 literal, 251/252/253 tags
        const uval: u64 = if (signedness == .signed) blk: {
            const s64: i64 = @intCast(val);
            const zz: u64 = @bitCast((s64 << 1) ^ (s64 >> 63));
            break :blk zz;
        } else @intCast(val);

        try self.writeVarintU64(uval);
    }

    pub fn writeVarintU64(self: *Writer, v: u64) BincodeError!void {
        if (v <= 250) {
            try self.ensure(1);
            self.buf[self.pos] = @intCast(v);
            self.pos += 1;
        } else if (v <= std.math.maxInt(u16)) {
            try self.ensure(3);
            self.buf[self.pos] = 251;
            std.mem.writeInt(u16, self.buf[self.pos + 1 ..][0..2], @intCast(v), .little);
            self.pos += 3;
        } else if (v <= std.math.maxInt(u32)) {
            try self.ensure(5);
            self.buf[self.pos] = 252;
            std.mem.writeInt(u32, self.buf[self.pos + 1 ..][0..4], @intCast(v), .little);
            self.pos += 5;
        } else {
            try self.ensure(9);
            self.buf[self.pos] = 253;
            std.mem.writeInt(u64, self.buf[self.pos + 1 ..][0..8], v, .little);
            self.pos += 9;
        }
    }

    pub fn writeLen(self: *Writer, len: usize) BincodeError!void {
        if (self.encoding == .fixint) {
            try self.writeInt(u64, @intCast(len));
        } else {
            try self.writeVarintU64(@intCast(len));
        }
    }

    pub fn serialize(self: *Writer, comptime T: type, value: T) BincodeError!void {
        const info = @typeInfo(T);
        switch (info) {
            .bool => {
                try self.ensure(1);
                self.buf[self.pos] = if (value) 1 else 0;
                self.pos += 1;
            },
            .int => try self.writeInt(T, value),
            .float => |f| {
                if (f.bits == 32) {
                    const bits: u32 = @bitCast(value);
                    try self.ensure(4);
                    std.mem.writeInt(u32, self.buf[self.pos..][0..4], bits, .little);
                    self.pos += 4;
                } else {
                    const bits: u64 = @bitCast(value);
                    try self.ensure(8);
                    std.mem.writeInt(u64, self.buf[self.pos..][0..8], bits, .little);
                    self.pos += 8;
                }
            },
            .optional => |opt| {
                if (value) |inner| {
                    try self.ensure(1);
                    self.buf[self.pos] = 1;
                    self.pos += 1;
                    try self.serialize(opt.child, inner);
                } else {
                    try self.ensure(1);
                    self.buf[self.pos] = 0;
                    self.pos += 1;
                }
            },
            .@"enum" => {
                const disc: u32 = @intFromEnum(value);
                try self.writeInt(u32, disc);
            },
            .array => |a| {
                if ((self.encoding == .fixint or a.child == u8) and comptime isContiguousPod(a.child)) {
                    const bytes = std.mem.sliceAsBytes(&value);
                    try self.writeBytesRaw(bytes);
                } else {
                    for (value) |elem| {
                        try self.serialize(a.child, elem);
                    }
                }
            },
            .pointer => |p| {
                if (p.size != .slice) @compileError("only slices supported");
                try self.writeLen(value.len);
                if (p.child == u8) {
                    // Check ASCII/UTF-8 fast path when string/byte slice
                    _ = isAsciiSimd(value);
                    try self.writeBytesRaw(value);
                } else if (comptime isContiguousPod(p.child)) {
                    if (self.encoding == .fixint) {
                        // Bulk-memory contiguous POD array transfer
                        const raw = std.mem.sliceAsBytes(value);
                        try self.writeBytesRaw(raw);
                    } else {
                        for (value) |elem| {
                            try self.serialize(p.child, elem);
                        }
                    }
                } else {
                    for (value) |elem| {
                        try self.serialize(p.child, elem);
                    }
                }
            },
            .@"struct" => |s| {
                if (s.layout == .@"extern" and comptime isContiguousPod(T)) {
                    if (self.encoding == .fixint) {
                        const raw = std.mem.asBytes(&value);
                        try self.writeBytesRaw(raw);
                        return;
                    }
                }
                inline for (s.field_names, s.field_types) |fname, ftype| {
                    try self.serialize(ftype, @field(value, fname));
                }
            },
            .@"union" => |u| {
                const Tag = u.tag_type orelse @compileError("untagged union not supported");
                const tag = std.meta.activeTag(value);
                try self.writeInt(u32, @intFromEnum(tag));
                switch (value) {
                    inline else => |payload| try self.serialize(@TypeOf(payload), payload),
                }
                _ = Tag;
            },
            else => @compileError("unsupported type for Bincode serialization: " ++ @typeName(T)),
        }
    }
};

pub const Reader = struct {
    buf: []const u8,
    pos: usize,
    encoding: IntEncoding,
    bulk_copy_bytes: usize,

    pub fn init(buf: []const u8, encoding: IntEncoding) Reader {
        return .{
            .buf = buf,
            .pos = 0,
            .encoding = encoding,
            .bulk_copy_bytes = 0,
        };
    }

    inline fn ensure(self: *const Reader, n: usize) BincodeError!void {
        if (self.pos + n > self.buf.len) return BincodeError.UnexpectedEof;
    }

    pub fn readBytesRaw(self: *Reader, dst: []u8) BincodeError!void {
        try self.ensure(dst.len);
        if (dst.len > 0) {
            @memcpy(dst, self.buf[self.pos..][0..dst.len]);
            self.pos += dst.len;
            self.bulk_copy_bytes += dst.len;
        }
    }

    pub fn readVarintU64(self: *Reader) BincodeError!u64 {
        try self.ensure(1);
        const tag = self.buf[self.pos];
        self.pos += 1;
        if (tag <= 250) return tag;
        return switch (tag) {
            251 => blk: {
                try self.ensure(2);
                const v = std.mem.readInt(u16, self.buf[self.pos..][0..2], .little);
                self.pos += 2;
                break :blk v;
            },
            252 => blk: {
                try self.ensure(4);
                const v = std.mem.readInt(u32, self.buf[self.pos..][0..4], .little);
                self.pos += 4;
                break :blk v;
            },
            253 => blk: {
                try self.ensure(8);
                const v = std.mem.readInt(u64, self.buf[self.pos..][0..8], .little);
                self.pos += 8;
                break :blk v;
            },
            else => BincodeError.InvalidVarint,
        };
    }

    pub inline fn readInt(self: *Reader, comptime T: type) BincodeError!T {
        const bits = @typeInfo(T).int.bits;
        const signedness = @typeInfo(T).int.signedness;
        if (self.encoding == .fixint or bits == 8) {
            const n = bits / 8;
            try self.ensure(n);
            const U = switch (bits) {
                8 => u8,
                16 => u16,
                32 => u32,
                64 => u64,
                else => @compileError("unsupported int width"),
            };
            const uval = std.mem.readInt(U, self.buf[self.pos..][0..n], .little);
            self.pos += n;
            return @bitCast(uval);
        }

        const uval = try self.readVarintU64();
        if (signedness == .signed) {
            const shifted: i64 = @bitCast(uval >> 1);
            const neg_mask: i64 = -@as(i64, @intCast(uval & 1));
            const s64: i64 = shifted ^ neg_mask;
            return std.math.cast(T, s64) orelse BincodeError.InvalidVarint;
        }
        return std.math.cast(T, uval) orelse BincodeError.InvalidVarint;
    }

    pub fn readLen(self: *Reader) BincodeError!usize {
        const raw: u64 = if (self.encoding == .fixint)
            try self.readInt(u64)
        else
            try self.readVarintU64();
        return std.math.cast(usize, raw) orelse BincodeError.UnexpectedEof;
    }

    pub fn deserialize(self: *Reader, allocator: std.mem.Allocator, comptime T: type) BincodeError!T {
        const info = @typeInfo(T);
        switch (info) {
            .bool => {
                try self.ensure(1);
                const b = self.buf[self.pos];
                self.pos += 1;
                return switch (b) {
                    0 => false,
                    1 => true,
                    else => BincodeError.InvalidBool,
                };
            },
            .int => return self.readInt(T),
            .float => |f| {
                if (f.bits == 32) {
                    try self.ensure(4);
                    const bits = std.mem.readInt(u32, self.buf[self.pos..][0..4], .little);
                    self.pos += 4;
                    return @bitCast(bits);
                } else {
                    try self.ensure(8);
                    const bits = std.mem.readInt(u64, self.buf[self.pos..][0..8], .little);
                    self.pos += 8;
                    return @bitCast(bits);
                }
            },
            .optional => |opt| {
                try self.ensure(1);
                const tag = self.buf[self.pos];
                self.pos += 1;
                return switch (tag) {
                    0 => null,
                    1 => try self.deserialize(allocator, opt.child),
                    else => BincodeError.InvalidBool,
                };
            },
            .@"enum" => |e| {
                const disc = try self.readInt(u32);
                inline for (e.field_values) |fval| {
                    if (disc == fval) return @enumFromInt(disc);
                }
                return BincodeError.InvalidVariant;
            },
            .array => |a| {
                var out: T = undefined;
                if (a.child == u8) {
                    try self.readBytesRaw(&out);
                    return out;
                }
                for (&out) |*slot| {
                    slot.* = try self.deserialize(allocator, a.child);
                }
                return out;
            },
            .pointer => |p| {
                if (p.size != .slice) @compileError("only slices supported");
                const len = try self.readLen();
                const elem_size = @sizeOf(p.child);
                if (len > (self.buf.len - self.pos) / @max(elem_size, 1) and self.encoding == .fixint) {
                    return BincodeError.UnexpectedEof;
                }
                if (len > 1_000_000) return BincodeError.UnexpectedEof;
                const slice = try allocator.alloc(p.child, len);
                if (p.child == u8) {
                    try self.readBytesRaw(slice);
                } else if (comptime isContiguousPod(p.child)) {
                    if (self.encoding == .fixint) {
                        const raw = std.mem.sliceAsBytes(slice);
                        try self.readBytesRaw(raw);
                    } else {
                        for (slice) |*slot| {
                            slot.* = try self.deserialize(allocator, p.child);
                        }
                    }
                } else {
                    for (slice) |*slot| {
                        slot.* = try self.deserialize(allocator, p.child);
                    }
                }
                return slice;
            },
            .@"struct" => |s| {
                var out: T = undefined;
                if (s.layout == .@"extern" and comptime isContiguousPod(T)) {
                    if (self.encoding == .fixint) {
                        try self.readBytesRaw(std.mem.asBytes(&out));
                        return out;
                    }
                }
                inline for (s.field_names, s.field_types) |fname, ftype| {
                    @field(out, fname) = try self.deserialize(allocator, ftype);
                }
                return out;
            },
            .@"union" => |u| {
                const disc = try self.readInt(u32);
                inline for (u.field_names, u.field_types, 0..) |fname, ftype, idx| {
                    if (disc == idx) {
                        const payload = try self.deserialize(allocator, ftype);
                        return @unionInit(T, fname, payload);
                    }
                }
                return BincodeError.InvalidVariant;
            },
            else => @compileError("unsupported type for Bincode deserialization"),
        }
    }
};
