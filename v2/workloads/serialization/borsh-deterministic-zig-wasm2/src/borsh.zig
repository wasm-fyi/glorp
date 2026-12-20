const std = @import("std");

pub const BorshError = error{
    UnexpectedEof,
    InvalidBool,
    InvalidOptionTag,
    InvalidEnumVariant,
    InvalidUtf8,
    NonCanonicalFloatNaN,
    DuplicateMapKey,
    LengthOverflow,
    BufferTooSmall,
    TrailingBytes,
    OutOfMemory,
};

pub const Encoder = struct {
    buf: []u8,
    pos: usize,

    pub fn init(buf: []u8) Encoder {
        return .{ .buf = buf, .pos = 0 };
    }

    pub fn written(self: *const Encoder) []const u8 {
        return self.buf[0..self.pos];
    }

    fn ensure(self: *const Encoder, n: usize) BorshError!void {
        if (self.pos + n > self.buf.len) return BorshError.BufferTooSmall;
    }

    pub fn writeByte(self: *Encoder, b: u8) BorshError!void {
        try self.ensure(1);
        self.buf[self.pos] = b;
        self.pos += 1;
    }

    pub fn writeBytesRaw(self: *Encoder, bytes: []const u8) BorshError!void {
        try self.ensure(bytes.len);
        @memcpy(self.buf[self.pos .. self.pos + bytes.len], bytes);
        self.pos += bytes.len;
    }

    pub fn writeBool(self: *Encoder, v: bool) BorshError!void {
        try self.writeByte(if (v) 1 else 0);
    }

    pub fn writeInt(self: *Encoder, comptime T: type, v: T) BorshError!void {
        const size = @sizeOf(T);
        try self.ensure(size);
        std.mem.writeInt(T, self.buf[self.pos..][0..size], v, .little);
        self.pos += size;
    }

    pub fn writeF32(self: *Encoder, v: f32) BorshError!void {
        if (std.math.isNan(v)) return BorshError.NonCanonicalFloatNaN;
        const bits: u32 = @bitCast(v);
        try self.writeInt(u32, bits);
    }

    pub fn writeF64(self: *Encoder, v: f64) BorshError!void {
        if (std.math.isNan(v)) return BorshError.NonCanonicalFloatNaN;
        const bits: u64 = @bitCast(v);
        try self.writeInt(u64, bits);
    }

    pub fn writeString(self: *Encoder, s: []const u8) BorshError!void {
        if (!std.unicode.utf8ValidateSlice(s)) return BorshError.InvalidUtf8;
        if (s.len > std.math.maxInt(u32)) return BorshError.LengthOverflow;
        try self.writeInt(u32, @intCast(s.len));
        try self.writeBytesRaw(s);
    }

    pub fn writeBytesVec(self: *Encoder, bytes: []const u8) BorshError!void {
        if (bytes.len > std.math.maxInt(u32)) return BorshError.LengthOverflow;
        try self.writeInt(u32, @intCast(bytes.len));
        try self.writeBytesRaw(bytes);
    }

    pub fn writeOptionHeader(self: *Encoder, is_some: bool) BorshError!void {
        try self.writeByte(if (is_some) 1 else 0);
    }

    pub fn writeHashMap(
        self: *Encoder,
        comptime K: type,
        comptime V: type,
        entries: []const MapEntry(K, V),
        alloc: std.mem.Allocator,
        comptime encodeKey: fn (*Encoder, K) BorshError!void,
        comptime encodeVal: fn (*Encoder, V) BorshError!void,
    ) BorshError!void {
        if (entries.len > std.math.maxInt(u32)) return BorshError.LengthOverflow;
        if (entries.len == 0) {
            try self.writeInt(u32, 0);
            return;
        }

        // Canonical Borsh HashMap serialization: serialize each key into bytes,
        // sort lexicographically by serialized key bytes, reject duplicate keys.
        const EncodedItem = struct {
            key_bytes: []u8,
            idx: usize,
        };

        var items = alloc.alloc(EncodedItem, entries.len) catch return BorshError.OutOfMemory;
        defer {
            for (items) |it| {
                if (it.key_bytes.len > 0) alloc.free(it.key_bytes);
            }
            alloc.free(items);
        }
        for (items) |*it| {
            it.* = .{ .key_bytes = &.{}, .idx = 0 };
        }

        var tmp_buf: [512]u8 = undefined;
        for (entries, 0..) |e, i| {
            var k_enc = Encoder.init(&tmp_buf);
            try encodeKey(&k_enc, e.key);
            const kb = alloc.dupe(u8, k_enc.written()) catch return BorshError.OutOfMemory;
            items[i] = .{ .key_bytes = kb, .idx = i };
        }

        std.mem.sort(EncodedItem, items, {}, struct {
            fn lessThan(_: void, a: EncodedItem, b: EncodedItem) bool {
                return std.mem.order(u8, a.key_bytes, b.key_bytes) == .lt;
            }
        }.lessThan);

        for (1..items.len) |i| {
            if (std.mem.eql(u8, items[i - 1].key_bytes, items[i].key_bytes)) {
                return BorshError.DuplicateMapKey;
            }
        }

        try self.writeInt(u32, @intCast(items.len));
        for (items) |it| {
            try self.writeBytesRaw(it.key_bytes);
            try encodeVal(self, entries[it.idx].val);
        }
    }
};

pub fn MapEntry(comptime K: type, comptime V: type) type {
    return struct {
        key: K,
        val: V,
    };
}

pub const Decoder = struct {
    buf: []const u8,
    pos: usize,

    pub fn init(buf: []const u8) Decoder {
        return .{ .buf = buf, .pos = 0 };
    }

    pub fn remaining(self: *const Decoder) usize {
        return self.buf.len - self.pos;
    }

    pub fn finish(self: *const Decoder) BorshError!void {
        if (self.pos != self.buf.len) return BorshError.TrailingBytes;
    }

    fn take(self: *Decoder, n: usize) BorshError![]const u8 {
        if (n > self.remaining()) return BorshError.UnexpectedEof;
        const s = self.buf[self.pos .. self.pos + n];
        self.pos += n;
        return s;
    }

    pub fn readByte(self: *Decoder) BorshError!u8 {
        const s = try self.take(1);
        return s[0];
    }

    pub fn readBool(self: *Decoder) BorshError!bool {
        const b = try self.readByte();
        return switch (b) {
            0 => false,
            1 => true,
            else => BorshError.InvalidBool,
        };
    }

    pub fn readInt(self: *Decoder, comptime T: type) BorshError!T {
        const size = @sizeOf(T);
        const s = try self.take(size);
        return std.mem.readInt(T, s[0..size], .little);
    }

    pub fn readF32(self: *Decoder) BorshError!f32 {
        const bits = try self.readInt(u32);
        const v: f32 = @bitCast(bits);
        if (std.math.isNan(v)) return BorshError.NonCanonicalFloatNaN;
        return v;
    }

    pub fn readF64(self: *Decoder) BorshError!f64 {
        const bits = try self.readInt(u64);
        const v: f64 = @bitCast(bits);
        if (std.math.isNan(v)) return BorshError.NonCanonicalFloatNaN;
        return v;
    }

    pub fn readFixedBytes(self: *Decoder, comptime N: usize) BorshError![N]u8 {
        const s = try self.take(N);
        var out: [N]u8 = undefined;
        @memcpy(&out, s);
        return out;
    }

    pub fn readString(self: *Decoder, alloc: std.mem.Allocator) BorshError![]u8 {
        const len = try self.readInt(u32);
        const s = try self.take(len);
        if (!std.unicode.utf8ValidateSlice(s)) return BorshError.InvalidUtf8;
        return alloc.dupe(u8, s) catch return BorshError.OutOfMemory;
    }

    pub fn readBytesVec(self: *Decoder, alloc: std.mem.Allocator) BorshError![]u8 {
        const len = try self.readInt(u32);
        const s = try self.take(len);
        return alloc.dupe(u8, s) catch return BorshError.OutOfMemory;
    }

    pub fn readOptionHeader(self: *Decoder) BorshError!bool {
        const tag = try self.readByte();
        return switch (tag) {
            0 => false,
            1 => true,
            else => BorshError.InvalidOptionTag,
        };
    }
};
