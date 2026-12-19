const std = @import("std");

pub const TagClass = enum(u2) {
    universal = 0,
    application = 1,
    context = 2,
    private = 3,
};

pub const Tag = struct {
    class: TagClass,
    constructed: bool,
    number: u32,
    raw: u8,
};

pub const TAG_INTEGER: u8 = 0x02;
pub const TAG_OCTET_STRING: u8 = 0x04;
pub const TAG_NULL: u8 = 0x05;
pub const TAG_OID: u8 = 0x06;
pub const TAG_SEQUENCE: u8 = 0x30;

pub const TAG_IPADDRESS: u8 = 0x40;
pub const TAG_COUNTER32: u8 = 0x41;
pub const TAG_GAUGE32: u8 = 0x42;
pub const TAG_TIMETICKS: u8 = 0x43;
pub const TAG_OPAQUE: u8 = 0x44;
pub const TAG_COUNTER64: u8 = 0x46;

pub const TAG_NO_SUCH_OBJECT: u8 = 0x80;
pub const TAG_NO_SUCH_INSTANCE: u8 = 0x81;
pub const TAG_END_OF_MIB_VIEW: u8 = 0x82;

pub const MAX_OID_ARCS: usize = 32;

pub const Oid = struct {
    arcs: [MAX_OID_ARCS]u32 = @splat(0),
    len: usize = 0,

    pub fn fromSlice(s: []const u32) Oid {
        var o = Oid{};
        const n = @min(s.len, MAX_OID_ARCS);
        @memcpy(o.arcs[0..n], s[0..n]);
        o.len = n;
        return o;
    }

    pub fn slice(self: *const Oid) []const u32 {
        return self.arcs[0..self.len];
    }

    pub fn cmp(a: []const u32, b: []const u32) std.math.Order {
        const min_len = @min(a.len, b.len);
        for (0..min_len) |i| {
            if (a[i] < b[i]) return .lt;
            if (a[i] > b[i]) return .gt;
        }
        if (a.len < b.len) return .lt;
        if (a.len > b.len) return .gt;
        return .eq;
    }

    pub fn hash(self: *const Oid) u64 {
        var h: u64 = 14695981039346656037;
        for (self.arcs[0..self.len]) |arc| {
            h ^= @as(u64, arc);
            h *%= 1099511628211;
        }
        return h;
    }
};

pub const BerValue = union(enum) {
    integer: i64,
    octet_string: []const u8,
    null_val: void,
    oid: Oid,
    ip_address: [4]u8,
    counter32: u32,
    gauge32: u32,
    timeticks: u32,
    counter64: u64,
    no_such_object: void,
    no_such_instance: void,
    end_of_mib_view: void,

    pub fn digest(self: BerValue) u64 {
        var h: u64 = 0x9e3779b97f4a7c15;
        switch (self) {
            .integer => |v| h ^= @as(u64, @bitCast(v)) ^ 0x11,
            .octet_string => |s| {
                h ^= @as(u64, s.len) ^ 0x22;
                for (s) |b| {
                    h = (h ^ b) *% 1099511628211;
                }
            },
            .null_val => h ^= 0x33,
            .oid => |o| h ^= o.hash() ^ 0x44,
            .ip_address => |ip| h ^= @as(u64, std.mem.readInt(u32, &ip, .big)) ^ 0x55,
            .counter32 => |v| h ^= @as(u64, v) ^ 0x66,
            .gauge32 => |v| h ^= @as(u64, v) ^ 0x77,
            .timeticks => |v| h ^= @as(u64, v) ^ 0x88,
            .counter64 => |v| h ^= v ^ 0x99,
            .no_such_object => h ^= 0xAA,
            .no_such_instance => h ^= 0xBB,
            .end_of_mib_view => h ^= 0xCC,
        }
        return h;
    }
};

pub const BerError = error{
    UnexpectedEof,
    IndefiniteLengthUnsupported,
    LengthOverflow,
    NonCanonicalLength,
    IntegerOverflow,
    InvalidOid,
    UnexpectedTag,
    TrailingBytes,
    BufferTooSmall,
};

pub const Tlv = struct {
    tag: Tag,
    header_len: usize,
    value: []const u8,
};

pub const Cursor = struct {
    buf: []const u8,
    pos: usize = 0,

    pub fn init(buf: []const u8) Cursor {
        return .{ .buf = buf, .pos = 0 };
    }

    pub fn remaining(self: *const Cursor) usize {
        return self.buf.len - self.pos;
    }

    pub fn readByte(self: *Cursor) BerError!u8 {
        if (self.pos >= self.buf.len) return BerError.UnexpectedEof;
        const b = self.buf[self.pos];
        self.pos += 1;
        return b;
    }

    pub fn readTlv(self: *Cursor) BerError!Tlv {
        const start = self.pos;
        const first = try self.readByte();
        const class: TagClass = @enumFromInt(@as(u2, @truncate(first >> 6)));
        const constructed = (first & 0x20) != 0;
        var number: u32 = first & 0x1F;
        if (number == 0x1F) {
            number = 0;
            var count: usize = 0;
            while (true) {
                if (count >= 4) return BerError.LengthOverflow;
                const b = try self.readByte();
                if (count == 0 and (b & 0x7F) == 0) return BerError.InvalidOid;
                number = (number << 7) | @as(u32, b & 0x7F);
                count += 1;
                if ((b & 0x80) == 0) break;
            }
        }

        const len_byte = try self.readByte();
        var len: usize = 0;
        if ((len_byte & 0x80) == 0) {
            len = len_byte;
        } else {
            const num_octets = len_byte & 0x7F;
            if (num_octets == 0) return BerError.IndefiniteLengthUnsupported;
            if (num_octets > 4) return BerError.LengthOverflow;
            for (0..num_octets) |_| {
                const b = try self.readByte();
                len = (len << 8) | @as(usize, b);
            }
        }

        if (len > self.remaining()) return BerError.UnexpectedEof;
        const val = self.buf[self.pos .. self.pos + len];
        const header_len = self.pos - start;
        self.pos += len;
        return Tlv{
            .tag = .{
                .class = class,
                .constructed = constructed,
                .number = number,
                .raw = first,
            },
            .header_len = header_len,
            .value = val,
        };
    }

    pub fn readSequence(self: *Cursor) BerError!Cursor {
        const tlv = try self.readTlv();
        if (tlv.tag.raw != TAG_SEQUENCE) return BerError.UnexpectedTag;
        return Cursor.init(tlv.value);
    }

    pub fn readInt(self: *Cursor) BerError!i64 {
        const tlv = try self.readTlv();
        if (tlv.tag.raw != TAG_INTEGER) return BerError.UnexpectedTag;
        return decodeSignedInt(tlv.value);
    }

    pub fn readOctetString(self: *Cursor) BerError![]const u8 {
        const tlv = try self.readTlv();
        if (tlv.tag.raw != TAG_OCTET_STRING) return BerError.UnexpectedTag;
        return tlv.value;
    }

    pub fn readOid(self: *Cursor) BerError!Oid {
        const tlv = try self.readTlv();
        if (tlv.tag.raw != TAG_OID) return BerError.UnexpectedTag;
        return decodeOidBytes(tlv.value);
    }
};

pub fn decodeSignedInt(bytes: []const u8) BerError!i64 {
    if (bytes.len == 0 or bytes.len > 8) return BerError.IntegerOverflow;
    const sign_ext: i64 = if ((bytes[0] & 0x80) != 0) -1 else 0;
    var acc: u64 = @bitCast(sign_ext);
    for (bytes) |b| {
        acc = (acc << 8) | @as(u64, b);
    }
    return @bitCast(acc);
}

pub fn decodeUnsignedInt(bytes: []const u8) BerError!u64 {
    if (bytes.len == 0 or bytes.len > 9) return BerError.IntegerOverflow;
    var acc: u64 = 0;
    for (bytes) |b| {
        acc = (acc << 8) | @as(u64, b);
    }
    return acc;
}

pub fn decodeOidBytes(bytes: []const u8) BerError!Oid {
    if (bytes.len == 0) return BerError.InvalidOid;
    var oid = Oid{};
    const first = bytes[0];
    if (first >= 80) {
        oid.arcs[0] = 2;
        oid.arcs[1] = @as(u32, first) - 80;
    } else if (first >= 40) {
        oid.arcs[0] = 1;
        oid.arcs[1] = @as(u32, first) - 40;
    } else {
        oid.arcs[0] = 0;
        oid.arcs[1] = @as(u32, first);
    }
    oid.len = 2;

    var i: usize = 1;
    while (i < bytes.len) {
        if (oid.len >= MAX_OID_ARCS) return BerError.InvalidOid;
        var arc: u32 = 0;
        var octets: usize = 0;
        while (true) {
            if (i >= bytes.len) return BerError.UnexpectedEof;
            const b = bytes[i];
            i += 1;
            if (octets == 0 and b == 0x80) return BerError.InvalidOid;
            if (octets >= 5) return BerError.InvalidOid;
            arc = (arc << 7) | @as(u32, b & 0x7F);
            octets += 1;
            if ((b & 0x80) == 0) break;
        }
        oid.arcs[oid.len] = arc;
        oid.len += 1;
    }
    return oid;
}

pub fn decodeValue(tlv: Tlv) BerError!BerValue {
    return switch (tlv.tag.raw) {
        TAG_INTEGER => .{ .integer = try decodeSignedInt(tlv.value) },
        TAG_OCTET_STRING => .{ .octet_string = tlv.value },
        TAG_NULL => .null_val,
        TAG_OID => .{ .oid = try decodeOidBytes(tlv.value) },
        TAG_IPADDRESS => blk: {
            if (tlv.value.len != 4) return BerError.LengthOverflow;
            var ip: [4]u8 = undefined;
            @memcpy(&ip, tlv.value);
            break :blk .{ .ip_address = ip };
        },
        TAG_COUNTER32 => .{ .counter32 = @truncate(try decodeUnsignedInt(tlv.value)) },
        TAG_GAUGE32 => .{ .gauge32 = @truncate(try decodeUnsignedInt(tlv.value)) },
        TAG_TIMETICKS => .{ .timeticks = @truncate(try decodeUnsignedInt(tlv.value)) },
        TAG_COUNTER64 => .{ .counter64 = try decodeUnsignedInt(tlv.value) },
        TAG_NO_SUCH_OBJECT => .no_such_object,
        TAG_NO_SUCH_INSTANCE => .no_such_instance,
        TAG_END_OF_MIB_VIEW => .end_of_mib_view,
        else => BerError.UnexpectedTag,
    };
}

pub const Writer = struct {
    buf: []u8,
    pos: usize = 0,

    pub fn init(buf: []u8) Writer {
        return .{ .buf = buf, .pos = 0 };
    }

    pub fn written(self: *const Writer) []u8 {
        return self.buf[0..self.pos];
    }

    pub fn writeByte(self: *Writer, b: u8) BerError!void {
        if (self.pos >= self.buf.len) return BerError.BufferTooSmall;
        self.buf[self.pos] = b;
        self.pos += 1;
    }

    pub fn writeBytes(self: *Writer, data: []const u8) BerError!void {
        if (self.pos + data.len > self.buf.len) return BerError.BufferTooSmall;
        @memcpy(self.buf[self.pos .. self.pos + data.len], data);
        self.pos += data.len;
    }

    pub fn writeLength(self: *Writer, len: usize) BerError!void {
        if (len < 128) {
            try self.writeByte(@truncate(len));
        } else if (len <= 0xFF) {
            try self.writeByte(0x81);
            try self.writeByte(@truncate(len));
        } else if (len <= 0xFFFF) {
            try self.writeByte(0x82);
            try self.writeByte(@truncate(len >> 8));
            try self.writeByte(@truncate(len));
        } else {
            try self.writeByte(0x83);
            try self.writeByte(@truncate(len >> 16));
            try self.writeByte(@truncate(len >> 8));
            try self.writeByte(@truncate(len));
        }
    }

    pub fn writeTlv(self: *Writer, tag: u8, payload: []const u8) BerError!void {
        try self.writeByte(tag);
        try self.writeLength(payload.len);
        try self.writeBytes(payload);
    }

    pub fn writeSignedInt(self: *Writer, tag: u8, val: i64) BerError!void {
        var tmp: [8]u8 = undefined;
        std.mem.writeInt(i64, &tmp, val, .big);
        var start: usize = 0;
        while (start < 7) {
            const cur = tmp[start];
            const next_msb = (tmp[start + 1] & 0x80) != 0;
            if ((cur == 0x00 and !next_msb) or (cur == 0xFF and next_msb)) {
                start += 1;
            } else {
                break;
            }
        }
        try self.writeTlv(tag, tmp[start..]);
    }

    pub fn writeUnsignedInt(self: *Writer, tag: u8, val: u64) BerError!void {
        var tmp: [9]u8 = undefined;
        tmp[0] = 0;
        std.mem.writeInt(u64, tmp[1..9], val, .big);
        var start: usize = 1;
        while (start < 8 and tmp[start] == 0) {
            start += 1;
        }
        if ((tmp[start] & 0x80) != 0) {
            start -= 1;
        }
        try self.writeTlv(tag, tmp[start..]);
    }

    pub fn writeOid(self: *Writer, oid: []const u32) BerError!void {
        var tmp: [128]u8 = undefined;
        var n: usize = 0;
        if (oid.len < 2) return BerError.InvalidOid;
        tmp[n] = @truncate(oid[0] * 40 + oid[1]);
        n += 1;
        for (oid[2..]) |arc| {
            var parts: [5]u8 = undefined;
            var k: usize = 0;
            var v = arc;
            parts[k] = @truncate(v & 0x7F);
            k += 1;
            v >>= 7;
            while (v > 0) {
                parts[k] = @truncate((v & 0x7F) | 0x80);
                k += 1;
                v >>= 7;
            }
            while (k > 0) {
                k -= 1;
                tmp[n] = parts[k];
                n += 1;
            }
        }
        try self.writeTlv(TAG_OID, tmp[0..n]);
    }

    pub fn writeValue(self: *Writer, val: BerValue) BerError!void {
        switch (val) {
            .integer => |v| try self.writeSignedInt(TAG_INTEGER, v),
            .octet_string => |s| try self.writeTlv(TAG_OCTET_STRING, s),
            .null_val => try self.writeTlv(TAG_NULL, &.{}),
            .oid => |o| try self.writeOid(o.slice()),
            .ip_address => |ip| try self.writeTlv(TAG_IPADDRESS, &ip),
            .counter32 => |v| try self.writeUnsignedInt(TAG_COUNTER32, v),
            .gauge32 => |v| try self.writeUnsignedInt(TAG_GAUGE32, v),
            .timeticks => |v| try self.writeUnsignedInt(TAG_TIMETICKS, v),
            .counter64 => |v| try self.writeUnsignedInt(TAG_COUNTER64, v),
            .no_such_object => try self.writeTlv(TAG_NO_SUCH_OBJECT, &.{}),
            .no_such_instance => try self.writeTlv(TAG_NO_SUCH_INSTANCE, &.{}),
            .end_of_mib_view => try self.writeTlv(TAG_END_OF_MIB_VIEW, &.{}),
        }
    }
};
