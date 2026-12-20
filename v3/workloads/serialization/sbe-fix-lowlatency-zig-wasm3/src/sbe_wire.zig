const std = @import("std");

pub const INT8_NULL: i8 = std.math.minInt(i8);
pub const INT16_NULL: i16 = std.math.minInt(i16);
pub const INT32_NULL: i32 = std.math.minInt(i32);
pub const INT64_NULL: i64 = std.math.minInt(i64);
pub const UINT8_NULL: u8 = std.math.maxInt(u8);
pub const UINT16_NULL: u16 = std.math.maxInt(u16);
pub const UINT32_NULL: u32 = std.math.maxInt(u32);
pub const UINT64_NULL: u64 = std.math.maxInt(u64);

pub const SbeError = error{
    BufferTooSmall,
    InvalidBlockLength,
    SchemaMismatch,
    InvalidGroupCount,
};

pub const MessageHeader = struct {
    pub const WIRE_SIZE: usize = 8;

    block_length: u16,
    template_id: u16,
    schema_id: u16,
    version: u16,

    pub fn encode(self: MessageHeader, buf: []u8, pos: usize) SbeError!usize {
        if (pos + WIRE_SIZE > buf.len) return SbeError.BufferTooSmall;
        writeU16(buf, pos + 0, self.block_length);
        writeU16(buf, pos + 2, self.template_id);
        writeU16(buf, pos + 4, self.schema_id);
        writeU16(buf, pos + 6, self.version);
        return pos + WIRE_SIZE;
    }

    pub fn decode(buf: []const u8, pos: usize) SbeError!MessageHeader {
        if (pos + WIRE_SIZE > buf.len) return SbeError.BufferTooSmall;
        return .{
            .block_length = readU16(buf, pos + 0),
            .template_id = readU16(buf, pos + 2),
            .schema_id = readU16(buf, pos + 4),
            .version = readU16(buf, pos + 6),
        };
    }
};

pub const GroupSizeEncoding = struct {
    pub const WIRE_SIZE: usize = 4;

    block_length: u16,
    num_in_group: u16,

    pub fn encode(self: GroupSizeEncoding, buf: []u8, pos: usize) SbeError!usize {
        if (pos + WIRE_SIZE > buf.len) return SbeError.BufferTooSmall;
        writeU16(buf, pos + 0, self.block_length);
        writeU16(buf, pos + 2, self.num_in_group);
        return pos + WIRE_SIZE;
    }

    pub fn decode(buf: []const u8, pos: usize) SbeError!GroupSizeEncoding {
        if (pos + WIRE_SIZE > buf.len) return SbeError.BufferTooSmall;
        return .{
            .block_length = readU16(buf, pos + 0),
            .num_in_group = readU16(buf, pos + 2),
        };
    }
};

/// Zero-allocation SBE wire cursor with `blockLength` schema evolution guard.
pub const ReaderCursor = struct {
    buf: []const u8,
    pos: usize,
    acting_version: u16,

    pub fn init(buf: []const u8, pos: usize, acting_version: u16) ReaderCursor {
        return .{ .buf = buf, .pos = pos, .acting_version = acting_version };
    }

    /// Reads fixed-size root/group block, enforcing `block_length` guard so newer
    /// wire messages with trailing fields are safely skipped without allocation.
    pub fn enterBlock(self: *ReaderCursor, wire_block_len: u16, min_supported_len: u16) SbeError!usize {
        const block_start = self.pos;
        const need: usize = @as(usize, wire_block_len);
        if (wire_block_len < min_supported_len and self.acting_version >= 1) {
            // Backward compatibility: older versions may have shorter blockLength;
            // still guard against truncated or corrupt buffer.
            if (block_start + need > self.buf.len) return SbeError.BufferTooSmall;
        }
        if (block_start + need > self.buf.len) return SbeError.BufferTooSmall;
        self.pos = block_start + need;
        return block_start;
    }

    pub fn readGroupHeader(self: *ReaderCursor) SbeError!GroupSizeEncoding {
        const g = try GroupSizeEncoding.decode(self.buf, self.pos);
        self.pos += GroupSizeEncoding.WIRE_SIZE;
        if (g.num_in_group > 4096) return SbeError.InvalidGroupCount;
        return g;
    }

    pub fn readVarData(self: *ReaderCursor) SbeError![]const u8 {
        if (self.pos + 2 > self.buf.len) return SbeError.BufferTooSmall;
        const len: usize = readU16(self.buf, self.pos);
        self.pos += 2;
        if (self.pos + len > self.buf.len) return SbeError.BufferTooSmall;
        const slice = self.buf[self.pos .. self.pos + len];
        self.pos += len;
        return slice;
    }

    pub fn fieldU8(self: *const ReaderCursor, block_start: usize, block_len: u16, offset: usize, since_ver: u16, default_val: u8) u8 {
        if (self.acting_version < since_ver or offset + 1 > block_len) return default_val;
        return self.buf[block_start + offset];
    }

    pub fn fieldI8(self: *const ReaderCursor, block_start: usize, block_len: u16, offset: usize, since_ver: u16, default_val: i8) i8 {
        if (self.acting_version < since_ver or offset + 1 > block_len) return default_val;
        return @bitCast(self.buf[block_start + offset]);
    }

    pub fn fieldU16(self: *const ReaderCursor, block_start: usize, block_len: u16, offset: usize, since_ver: u16, default_val: u16) u16 {
        if (self.acting_version < since_ver or offset + 2 > block_len) return default_val;
        return readU16(self.buf, block_start + offset);
    }

    pub fn fieldI16(self: *const ReaderCursor, block_start: usize, block_len: u16, offset: usize, since_ver: u16, default_val: i16) i16 {
        if (self.acting_version < since_ver or offset + 2 > block_len) return default_val;
        return @bitCast(readU16(self.buf, block_start + offset));
    }

    pub fn fieldU32(self: *const ReaderCursor, block_start: usize, block_len: u16, offset: usize, since_ver: u16, default_val: u32) u32 {
        if (self.acting_version < since_ver or offset + 4 > block_len) return default_val;
        return readU32(self.buf, block_start + offset);
    }

    pub fn fieldI32(self: *const ReaderCursor, block_start: usize, block_len: u16, offset: usize, since_ver: u16, default_val: i32) i32 {
        if (self.acting_version < since_ver or offset + 4 > block_len) return default_val;
        return @bitCast(readU32(self.buf, block_start + offset));
    }

    pub fn fieldU64(self: *const ReaderCursor, block_start: usize, block_len: u16, offset: usize, since_ver: u16, default_val: u64) u64 {
        if (self.acting_version < since_ver or offset + 8 > block_len) return default_val;
        return readU64(self.buf, block_start + offset);
    }

    pub fn fieldI64(self: *const ReaderCursor, block_start: usize, block_len: u16, offset: usize, since_ver: u16, default_val: i64) i64 {
        if (self.acting_version < since_ver or offset + 8 > block_len) return default_val;
        return @bitCast(readU64(self.buf, block_start + offset));
    }

    pub fn fieldBytes(self: *const ReaderCursor, block_start: usize, block_len: u16, offset: usize, comptime N: usize, since_ver: u16) [N]u8 {
        var out: [N]u8 = @splat(0);
        if (self.acting_version < since_ver or offset + N > block_len) return out;
        @memcpy(&out, self.buf[block_start + offset .. block_start + offset + N]);
        return out;
    }
};

pub const WriterCursor = struct {
    buf: []u8,
    pos: usize,

    pub fn init(buf: []u8, pos: usize) WriterCursor {
        return .{ .buf = buf, .pos = pos };
    }

    pub fn reserveBlock(self: *WriterCursor, block_len: u16) SbeError!usize {
        const start = self.pos;
        const len: usize = @as(usize, block_len);
        if (start + len > self.buf.len) return SbeError.BufferTooSmall;
        @memset(self.buf[start .. start + len], 0);
        self.pos = start + len;
        return start;
    }

    pub fn writeGroupHeader(self: *WriterCursor, block_len: u16, count: u16) SbeError!void {
        const next = try (GroupSizeEncoding{
            .block_length = block_len,
            .num_in_group = count,
        }).encode(self.buf, self.pos);
        self.pos = next;
    }

    pub fn writeVarData(self: *WriterCursor, data: []const u8) SbeError!void {
        if (data.len > 65535 or self.pos + 2 + data.len > self.buf.len) {
            return SbeError.BufferTooSmall;
        }
        writeU16(self.buf, self.pos, @intCast(data.len));
        self.pos += 2;
        if (data.len > 0) {
            @memcpy(self.buf[self.pos .. self.pos + data.len], data);
            self.pos += data.len;
        }
    }

    pub fn putU8(self: *WriterCursor, base: usize, offset: usize, v: u8) void {
        self.buf[base + offset] = v;
    }

    pub fn putI8(self: *WriterCursor, base: usize, offset: usize, v: i8) void {
        self.buf[base + offset] = @bitCast(v);
    }

    pub fn putU16(self: *WriterCursor, base: usize, offset: usize, v: u16) void {
        writeU16(self.buf, base + offset, v);
    }

    pub fn putI16(self: *WriterCursor, base: usize, offset: usize, v: i16) void {
        writeU16(self.buf, base + offset, @bitCast(v));
    }

    pub fn putU32(self: *WriterCursor, base: usize, offset: usize, v: u32) void {
        writeU32(self.buf, base + offset, v);
    }

    pub fn putI32(self: *WriterCursor, base: usize, offset: usize, v: i32) void {
        writeU32(self.buf, base + offset, @bitCast(v));
    }

    pub fn putU64(self: *WriterCursor, base: usize, offset: usize, v: u64) void {
        writeU64(self.buf, base + offset, v);
    }

    pub fn putI64(self: *WriterCursor, base: usize, offset: usize, v: i64) void {
        writeU64(self.buf, base + offset, @bitCast(v));
    }

    pub fn putBytes(self: *WriterCursor, base: usize, offset: usize, src: []const u8) void {
        @memcpy(self.buf[base + offset .. base + offset + src.len], src);
    }
};

pub inline fn readU16(buf: []const u8, off: usize) u16 {
    return @as(u16, buf[off]) | (@as(u16, buf[off + 1]) << 8);
}

pub inline fn readU32(buf: []const u8, off: usize) u32 {
    return @as(u32, buf[off]) |
        (@as(u32, buf[off + 1]) << 8) |
        (@as(u32, buf[off + 2]) << 16) |
        (@as(u32, buf[off + 3]) << 24);
}

pub inline fn readU64(buf: []const u8, off: usize) u64 {
    return @as(u64, readU32(buf, off)) | (@as(u64, readU32(buf, off + 4)) << 32);
}

pub inline fn writeU16(buf: []u8, off: usize, v: u16) void {
    buf[off] = @truncate(v);
    buf[off + 1] = @truncate(v >> 8);
}

pub inline fn writeU32(buf: []u8, off: usize, v: u32) void {
    buf[off] = @truncate(v);
    buf[off + 1] = @truncate(v >> 8);
    buf[off + 2] = @truncate(v >> 16);
    buf[off + 3] = @truncate(v >> 24);
}

pub inline fn writeU64(buf: []u8, off: usize, v: u64) void {
    writeU32(buf, off, @truncate(v));
    writeU32(buf, off + 4, @truncate(v >> 32));
}
