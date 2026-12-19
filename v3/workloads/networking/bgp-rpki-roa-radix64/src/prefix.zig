const std = @import("std");

pub const RovState = enum(u8) {
    not_found = 0,
    valid = 1,
    invalid_asn = 2,
    invalid_length = 3,
    invalid_as0 = 4,

    pub fn isInvalid(self: RovState) bool {
        return switch (self) {
            .invalid_asn, .invalid_length, .invalid_as0 => true,
            else => false,
        };
    }
};

pub const BgpOrigin = enum(u8) {
    igp = 0,
    egp = 1,
    incomplete = 2,
};

pub const BgpPathAttr = struct {
    peer_id: u8,
    origin: BgpOrigin,
    as_path_len: u8,
    flags: u8,
    origin_asn: u32,
    local_pref: u32,
    med: u32,
    router_id: u32,
};

/// Canonical host-order IPv4 CIDR prefix (unused host bits masked to zero).
pub const Prefix4 = struct {
    addr: u32,
    len: u8,

    pub inline fn maskFor(len: u8) u32 {
        if (len == 0) return 0;
        if (len >= 32) return 0xFFFF_FFFF;
        return @as(u32, 0xFFFF_FFFF) << @intCast(32 - len);
    }

    pub inline fn make(raw_addr: u32, len: u8) Prefix4 {
        const clamped: u8 = @min(len, 32);
        return .{ .addr = raw_addr & maskFor(clamped), .len = clamped };
    }

    pub inline fn getBit(self: Prefix4, bit_idx: u8) u1 {
        return @intCast((self.addr >> @intCast(31 - bit_idx)) & 1);
    }

    pub inline fn lcp(a: Prefix4, b: Prefix4) u8 {
        const min_len = @min(a.len, b.len);
        const diff = a.addr ^ b.addr;
        const common: u8 = @intCast(@clz(diff));
        return @min(min_len, common);
    }

    pub inline fn covers(self: Prefix4, other: Prefix4) bool {
        if (self.len > other.len) return false;
        return (other.addr & maskFor(self.len)) == self.addr;
    }

    pub inline fn eql(self: Prefix4, other: Prefix4) bool {
        return self.len == other.len and self.addr == other.addr;
    }
};

/// Canonical network-order IPv6 CIDR prefix using SIMD128 byte-vector ops.
pub const Prefix6 = struct {
    bytes: [16]u8,
    len: u8,

    pub fn make(raw: [16]u8, len: u8) Prefix6 {
        const clamped: u8 = @min(len, 128);
        var mask_bytes: [16]u8 = @splat(0);
        const full_bytes: usize = clamped / 8;
        const rem_bits: u3 = @intCast(clamped % 8);
        for (0..full_bytes) |i| {
            mask_bytes[i] = 0xFF;
        }
        if (rem_bits > 0 and full_bytes < 16) {
            mask_bytes[full_bytes] = @as(u8, 0xFF) << @intCast(8 - @as(u4, rem_bits));
        }
        const v_raw: @Vector(16, u8) = raw;
        const v_mask: @Vector(16, u8) = mask_bytes;
        return .{
            .bytes = v_raw & v_mask,
            .len = clamped,
        };
    }

    pub inline fn getBit(self: Prefix6, bit_idx: u8) u1 {
        const byte_i: usize = bit_idx >> 3;
        const shift: u3 = @intCast(7 - (bit_idx & 7));
        return @intCast((self.bytes[byte_i] >> shift) & 1);
    }

    /// SIMD128 longest common prefix length for two IPv6 prefixes.
    pub fn lcp(a: Prefix6, b: Prefix6) u8 {
        const min_len = @min(a.len, b.len);
        const va: @Vector(16, u8) = a.bytes;
        const vb: @Vector(16, u8) = b.bytes;
        const diff_arr: [16]u8 = va ^ vb;

        // Scan 64-bit big-endian halves for fast leading-zero count
        const hi = std.mem.readInt(u64, diff_arr[0..8], .big);
        if (hi != 0) {
            const c: u8 = @intCast(@clz(hi));
            return @min(min_len, c);
        }
        const lo = std.mem.readInt(u64, diff_arr[8..16], .big);
        const c: u8 = @intCast(64 + @as(u8, @intCast(@clz(lo))));
        return @min(min_len, c);
    }

    pub inline fn covers(self: Prefix6, other: Prefix6) bool {
        if (self.len > other.len) return false;
        return lcp(self, other) >= self.len;
    }

    pub inline fn eql(self: Prefix6, other: Prefix6) bool {
        if (self.len != other.len) return false;
        const va: @Vector(16, u8) = self.bytes;
        const vb: @Vector(16, u8) = other.bytes;
        const eq: @Vector(16, bool) = va == vb;
        return @reduce(.And, eq);
    }
};
