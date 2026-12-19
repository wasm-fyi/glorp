const std = @import("std");
const vs = @import("varint_simd.zig");

pub const WIRE_VARINT: u3 = 0;
pub const WIRE_LEN: u3 = 2;

pub const FieldKind = enum {
    uint64_packed,
    sint64_packed,
    int64_packed,
};

pub fn encodePackedField(
    allocator: std.mem.Allocator,
    field_num: u32,
    kind: FieldKind,
    values: []const i64,
    out_buf: *std.ArrayListUnmanaged(u8),
) !void {
    // Encode raw varints into temporary scratch first so we know exact byte length
    var payload: [4096]u8 = undefined;
    var p_len: usize = 0;

    for (values) |v| {
        const uval: u64 = switch (kind) {
            .uint64_packed => @bitCast(v),
            .sint64_packed => vs.zigzagEncode64(v),
            .int64_packed => @bitCast(v),
        };
        const wrote = vs.encodeVarint64(payload[p_len..], uval) orelse return error.BufferTooSmall;
        p_len += wrote;
    }

    // Write Protobuf field tag: (field_num << 3) | WIRE_LEN
    var hdr: [16]u8 = undefined;
    const tag: u64 = (@as(u64, field_num) << 3) | WIRE_LEN;
    const t_len = vs.encodeVarint64(&hdr, tag) orelse return error.BufferTooSmall;
    const l_len = vs.encodeVarint64(hdr[t_len..], p_len) orelse return error.BufferTooSmall;

    try out_buf.appendSlice(allocator, hdr[0 .. t_len + l_len]);
    try out_buf.appendSlice(allocator, payload[0..p_len]);
}

pub const ParsedField = struct {
    field_num: u32,
    payload: []const u8,
    next_offset: usize,
};

pub fn readNextLengthDelimitedField(wire: []const u8, offset: usize) ?ParsedField {
    if (offset >= wire.len) return null;
    const t = vs.decodeVarint64ScalarOne(wire[offset..]);
    if (!t.ok) return null;
    const wire_type: u3 = @truncate(t.val);
    if (wire_type != WIRE_LEN) return null;
    const field_num: u32 = @truncate(t.val >> 3);

    const len_off = offset + t.len;
    const l = vs.decodeVarint64ScalarOne(wire[len_off..]);
    if (!l.ok) return null;
    const data_start = len_off + l.len;
    const data_end = data_start + @as(usize, @intCast(l.val));
    if (data_end > wire.len) return null;

    return .{
        .field_num = field_num,
        .payload = wire[data_start..data_end],
        .next_offset = data_end,
    };
}
