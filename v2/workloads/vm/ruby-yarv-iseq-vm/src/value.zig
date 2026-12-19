const std = @import("std");

pub const Tag = enum(u4) {
    nil = 0,
    false_val = 1,
    true_val = 2,
    fixnum = 3,
    symbol = 4,
    object = 5,
    array = 6,
    range = 7,
    proc_val = 8,
};

pub const Value = packed struct(u64) {
    payload: i60,
    tag: Tag,

    pub const NIL = Value{ .payload = 0, .tag = .nil };
    pub const FALSE = Value{ .payload = 0, .tag = .false_val };
    pub const TRUE = Value{ .payload = 1, .tag = .true_val };

    pub inline fn fixnum(n: i64) Value {
        return .{ .payload = @truncate(n), .tag = .fixnum };
    }

    pub inline fn symbol(id: u32) Value {
        return .{ .payload = @intCast(id), .tag = .symbol };
    }

    pub inline fn object(idx: u32) Value {
        return .{ .payload = @intCast(idx), .tag = .object };
    }

    pub inline fn array(idx: u32) Value {
        return .{ .payload = @intCast(idx), .tag = .array };
    }

    pub inline fn range(idx: u32) Value {
        return .{ .payload = @intCast(idx), .tag = .range };
    }

    pub inline fn procVal(idx: u32) Value {
        return .{ .payload = @intCast(idx), .tag = .proc_val };
    }

    pub inline fn boolean(b: bool) Value {
        return if (b) TRUE else FALSE;
    }

    pub inline fn isTruthy(self: Value) bool {
        return self.tag != .nil and self.tag != .false_val;
    }

    pub inline fn asInt(self: Value) i64 {
        return @intCast(self.payload);
    }

    pub inline fn asU32(self: Value) u32 {
        return @truncate(@as(u64, @bitCast(self)));
    }

    pub inline fn equals(self: Value, other: Value) bool {
        return @as(u64, @bitCast(self)) == @as(u64, @bitCast(other));
    }
};

pub fn hashValue(v: Value) u64 {
    const raw: u64 = @bitCast(v);
    var buf: [8]u8 = undefined;
    std.mem.writeInt(u64, &buf, raw, .little);
    return std.hash.Wyhash.hash(0x9e3779b97f4a7c15, &buf);
}
