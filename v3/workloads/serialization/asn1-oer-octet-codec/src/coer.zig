const std = @import("std");

pub const CoerError = error{
    BufferOverflow,
    UnexpectedEof,
    NonCanonicalLength,
    InvalidTag,
    InvalidBool,
    InvalidPreamble,
    OutOfRange,
};

pub const TagClass = enum(u2) {
    universal = 0,
    application = 1,
    context = 2,
    private = 3,
};

pub const CoerWriter = struct {
    buf: []u8,
    pos: usize = 0,

    pub fn init(buf: []u8) CoerWriter {
        return .{ .buf = buf, .pos = 0 };
    }

    pub fn written(self: *const CoerWriter) []const u8 {
        return self.buf[0..self.pos];
    }

    pub inline fn writeByte(self: *CoerWriter, b: u8) CoerError!void {
        if (self.pos >= self.buf.len) {
            @branchHint(.unlikely);
            return error.BufferOverflow;
        }
        self.buf[self.pos] = b;
        self.pos += 1;
    }

    pub fn writeBytes(self: *CoerWriter, src: []const u8) CoerError!void {
        if (self.pos + src.len > self.buf.len) {
            @branchHint(.unlikely);
            return error.BufferOverflow;
        }
        @memcpy(self.buf[self.pos .. self.pos + src.len], src);
        self.pos += src.len;
    }

    pub fn writeU16(self: *CoerWriter, v: u16) CoerError!void {
        var tmp: [2]u8 = undefined;
        std.mem.writeInt(u16, &tmp, v, .big);
        try self.writeBytes(&tmp);
    }

    pub fn writeU32(self: *CoerWriter, v: u32) CoerError!void {
        var tmp: [4]u8 = undefined;
        std.mem.writeInt(u32, &tmp, v, .big);
        try self.writeBytes(&tmp);
    }

    pub fn writeI32(self: *CoerWriter, v: i32) CoerError!void {
        var tmp: [4]u8 = undefined;
        std.mem.writeInt(i32, &tmp, v, .big);
        try self.writeBytes(&tmp);
    }

    pub fn writeU64(self: *CoerWriter, v: u64) CoerError!void {
        var tmp: [8]u8 = undefined;
        std.mem.writeInt(u64, &tmp, v, .big);
        try self.writeBytes(&tmp);
    }

    /// ITU-T X.696 Section 8.6 Canonical Length Determinant
    pub fn writeLength(self: *CoerWriter, len: usize) CoerError!void {
        if (len <= 127) {
            @branchHint(.likely);
            try self.writeByte(@intCast(len));
            return;
        } else {
            @branchHint(.unlikely);
            var tmp: [8]u8 = undefined;
            std.mem.writeInt(u64, &tmp, @intCast(len), .big);
            var start: usize = 0;
            while (start < 7 and tmp[start] == 0) : (start += 1) {}
            const n_octets: u8 = @intCast(8 - start);
            try self.writeByte(0x80 | n_octets);
            try self.writeBytes(tmp[start..8]);
        }
    }

    /// ITU-T X.696 Section 8.7 Tag encoding (used in CHOICE)
    pub fn writeTag(self: *CoerWriter, class: TagClass, number: u32) CoerError!void {
        const cls_bits: u8 = @as(u8, @intFromEnum(class)) << 6;
        if (number < 63) {
            @branchHint(.likely);
            try self.writeByte(cls_bits | @as(u8, @intCast(number)));
            return;
        } else {
            @branchHint(.unlikely);
            try self.writeByte(cls_bits | 63);
            var parts: [5]u8 = undefined;
            var count: usize = 0;
            var v = number;
            parts[count] = @intCast(v & 0x7F);
            count += 1;
            v >>= 7;
            while (v > 0) {
                parts[count] = @intCast((v & 0x7F) | 0x80);
                count += 1;
                v >>= 7;
            }
            var i: usize = count;
            while (i > 0) {
                i -= 1;
                try self.writeByte(parts[i]);
            }
        }
    }

    /// ITU-T X.696 Unconstrained Unsigned Integer
    pub fn writeUnconstrainedUint(self: *CoerWriter, val: u64) CoerError!void {
        if (val == 0) {
            try self.writeLength(1);
            try self.writeByte(0);
            return;
        }
        var tmp: [8]u8 = undefined;
        std.mem.writeInt(u64, &tmp, val, .big);
        var start: usize = 0;
        while (start < 7 and tmp[start] == 0) : (start += 1) {}
        try self.writeLength(8 - start);
        try self.writeBytes(tmp[start..8]);
    }

    /// ITU-T X.696 Canonical Octet String (variable length)
    pub fn writeOctetString(self: *CoerWriter, data: []const u8) CoerError!void {
        try self.writeLength(data.len);
        try self.writeBytes(data);
    }

    /// ITU-T X.696 Canonical SEQUENCE preamble (extension bit + optional mask bits)
    pub fn writeSequencePreamble(self: *CoerWriter, has_ext: bool, optional_bits: []const bool) CoerError!void {
        const total_bits = 1 + optional_bits.len;
        const n_bytes = (total_bits + 7) / 8;
        if (self.pos + n_bytes > self.buf.len) {
            @branchHint(.unlikely);
            return error.BufferOverflow;
        }
        @memset(self.buf[self.pos .. self.pos + n_bytes], 0);
        if (has_ext) {
            self.buf[self.pos] |= 0x80;
        }
        for (optional_bits, 0..) |present, idx| {
            if (present) {
                const bit_idx = 1 + idx;
                const byte_i = bit_idx / 8;
                const bit_in_byte: u3 = @intCast(7 - (bit_idx % 8));
                self.buf[self.pos + byte_i] |= (@as(u8, 1) << bit_in_byte);
            }
        }
        self.pos += n_bytes;
    }

    /// ITU-T X.696 SEQUENCE OF count (length determinant + big-endian count)
    pub fn writeSequenceOfCount(self: *CoerWriter, count: usize) CoerError!void {
        try self.writeUnconstrainedUint(@intCast(count));
    }
};

pub const CoerReader = struct {
    buf: []const u8,
    pos: usize = 0,

    pub fn init(buf: []const u8) CoerReader {
        return .{ .buf = buf, .pos = 0 };
    }

    pub inline fn readByte(self: *CoerReader) CoerError!u8 {
        if (self.pos >= self.buf.len) {
            @branchHint(.unlikely);
            return error.UnexpectedEof;
        }
        const b = self.buf[self.pos];
        self.pos += 1;
        return b;
    }

    pub fn readBytes(self: *CoerReader, out: []u8) CoerError!void {
        if (self.pos + out.len > self.buf.len) {
            @branchHint(.unlikely);
            return error.UnexpectedEof;
        }
        @memcpy(out, self.buf[self.pos .. self.pos + out.len]);
        self.pos += out.len;
    }

    pub fn readSlice(self: *CoerReader, len: usize) CoerError![]const u8 {
        if (self.pos + len > self.buf.len) {
            @branchHint(.unlikely);
            return error.UnexpectedEof;
        }
        const sl = self.buf[self.pos .. self.pos + len];
        self.pos += len;
        return sl;
    }

    pub fn readU16(self: *CoerReader) CoerError!u16 {
        var tmp: [2]u8 = undefined;
        try self.readBytes(&tmp);
        return std.mem.readInt(u16, &tmp, .big);
    }

    pub fn readU32(self: *CoerReader) CoerError!u32 {
        var tmp: [4]u8 = undefined;
        try self.readBytes(&tmp);
        return std.mem.readInt(u32, &tmp, .big);
    }

    pub fn readI32(self: *CoerReader) CoerError!i32 {
        var tmp: [4]u8 = undefined;
        try self.readBytes(&tmp);
        return std.mem.readInt(i32, &tmp, .big);
    }

    pub fn readU64(self: *CoerReader) CoerError!u64 {
        var tmp: [8]u8 = undefined;
        try self.readBytes(&tmp);
        return std.mem.readInt(u64, &tmp, .big);
    }

    pub fn readLength(self: *CoerReader) CoerError!usize {
        const first = try self.readByte();
        if ((first & 0x80) == 0) {
            @branchHint(.likely);
            return @intCast(first);
        } else {
            @branchHint(.unlikely);
            const n_octets: usize = @intCast(first & 0x7F);
            if (n_octets == 0 or n_octets > 8) return error.NonCanonicalLength;
            var val: usize = 0;
            for (0..n_octets) |idx| {
                const b = try self.readByte();
                if (idx == 0 and b == 0) return error.NonCanonicalLength;
                val = (val << 8) | @as(usize, b);
            }
            if (val <= 127) return error.NonCanonicalLength;
            return val;
        }
    }

    pub fn readTag(self: *CoerReader) CoerError!struct { class: TagClass, number: u32 } {
        const first = try self.readByte();
        const class: TagClass = @enumFromInt(@as(u2, @intCast(first >> 6)));
        const low = first & 0x3F;
        if (low < 63) {
            @branchHint(.likely);
            return .{ .class = class, .number = low };
        } else {
            @branchHint(.unlikely);
            var num: u32 = 0;
            for (0..5) |_| {
                const b = try self.readByte();
                num = (num << 7) | @as(u32, b & 0x7F);
                if ((b & 0x80) == 0) {
                    return .{ .class = class, .number = num };
                }
            }
            return error.InvalidTag;
        }
    }

    pub fn readUnconstrainedUint(self: *CoerReader) CoerError!u64 {
        const n = try self.readLength();
        if (n == 0 or n > 8) return error.OutOfRange;
        var val: u64 = 0;
        for (0..n) |idx| {
            const b = try self.readByte();
            if (n > 1 and idx == 0 and b == 0) return error.NonCanonicalLength;
            val = (val << 8) | @as(u64, b);
        }
        return val;
    }

    pub fn readOctetString(self: *CoerReader) CoerError![]const u8 {
        const n = try self.readLength();
        return self.readSlice(n);
    }

    pub fn readSequencePreamble(self: *CoerReader, optional_out: []bool) CoerError!bool {
        const total_bits = 1 + optional_out.len;
        const n_bytes = (total_bits + 7) / 8;
        const bytes = try self.readSlice(n_bytes);
        const has_ext = (bytes[0] & 0x80) != 0;
        for (optional_out, 0..) |*dst, idx| {
            const bit_idx = 1 + idx;
            const byte_i = bit_idx / 8;
            const bit_in_byte: u3 = @intCast(7 - (bit_idx % 8));
            dst.* = (bytes[byte_i] & (@as(u8, 1) << bit_in_byte)) != 0;
        }
        return has_ext;
    }
};
