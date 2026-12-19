const std = @import("std");

pub const MAX_HEADER_SIZE: u64 = 100 * 1024 * 1024;

pub const Dtype = enum {
    BOOL,
    U8,
    I8,
    F8_E4M3,
    F8_E5M2,
    I16,
    U16,
    F16,
    BF16,
    I32,
    U32,
    F32,
    I64,
    U64,
    F64,

    pub fn name(self: Dtype) []const u8 {
        return switch (self) {
            .BOOL => "BOOL",
            .U8 => "U8",
            .I8 => "I8",
            .F8_E4M3 => "F8_E4M3",
            .F8_E5M2 => "F8_E5M2",
            .I16 => "I16",
            .U16 => "U16",
            .F16 => "F16",
            .BF16 => "BF16",
            .I32 => "I32",
            .U32 => "U32",
            .F32 => "F32",
            .I64 => "I64",
            .U64 => "U64",
            .F64 => "F64",
        };
    }

    pub fn byteSize(self: Dtype) u64 {
        return switch (self) {
            .BOOL, .U8, .I8, .F8_E4M3, .F8_E5M2 => 1,
            .I16, .U16, .F16, .BF16 => 2,
            .I32, .U32, .F32 => 4,
            .I64, .U64, .F64 => 8,
        };
    }

    pub fn fromString(s: []const u8) ?Dtype {
        if (std.mem.eql(u8, s, "BOOL")) return .BOOL;
        if (std.mem.eql(u8, s, "U8")) return .U8;
        if (std.mem.eql(u8, s, "I8")) return .I8;
        if (std.mem.eql(u8, s, "F8_E4M3")) return .F8_E4M3;
        if (std.mem.eql(u8, s, "F8_E5M2")) return .F8_E5M2;
        if (std.mem.eql(u8, s, "I16")) return .I16;
        if (std.mem.eql(u8, s, "U16")) return .U16;
        if (std.mem.eql(u8, s, "F16")) return .F16;
        if (std.mem.eql(u8, s, "BF16")) return .BF16;
        if (std.mem.eql(u8, s, "I32")) return .I32;
        if (std.mem.eql(u8, s, "U32")) return .U32;
        if (std.mem.eql(u8, s, "F32")) return .F32;
        if (std.mem.eql(u8, s, "I64")) return .I64;
        if (std.mem.eql(u8, s, "U64")) return .U64;
        if (std.mem.eql(u8, s, "F64")) return .F64;
        return null;
    }
};

pub const TensorSpec = struct {
    name: []const u8,
    dtype: Dtype,
    shape: []const u64,
    payload: []const u8,
};

pub fn checkedTensorBytes(dtype: Dtype, shape: []const u64) ?u64 {
    var elems: u64 = 1;
    for (shape) |d| {
        const mul = @mulWithOverflow(elems, d);
        if (mul[1] != 0) return null;
        elems = mul[0];
    }
    const total = @mulWithOverflow(elems, dtype.byteSize());
    if (total[1] != 0) return null;
    return total[0];
}

fn appendJsonStr(allocator: std.mem.Allocator, out: *std.ArrayListUnmanaged(u8), s: []const u8) !void {
    try out.append(allocator, '"');
    for (s) |c| {
        if (c == '"' or c == '\\') {
            try out.append(allocator, '\\');
        }
        try out.append(allocator, c);
    }
    try out.append(allocator, '"');
}

fn appendU64Dec(allocator: std.mem.Allocator, out: *std.ArrayListUnmanaged(u8), v: u64) !void {
    var buf: [24]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, "{d}", .{v}) catch unreachable;
    try out.appendSlice(allocator, s);
}

// Builds a complete 8-byte-aligned .safetensors binary image in memory
pub fn buildSafeTensorsImage(
    allocator: std.mem.Allocator,
    tensors: []const TensorSpec,
    format_tag: []const u8,
    shard_id: []const u8,
) ![]u8 {
    var json_hdr: std.ArrayListUnmanaged(u8) = .empty;
    try json_hdr.appendSlice(allocator, "{\"__metadata__\":{\"format\":");
    try appendJsonStr(allocator, &json_hdr, format_tag);
    try json_hdr.appendSlice(allocator, ",\"shard\":");
    try appendJsonStr(allocator, &json_hdr, shard_id);
    try json_hdr.append(allocator, '}');

    var cur_off: u64 = 0;
    for (tensors) |t| {
        const expected = checkedTensorBytes(t.dtype, t.shape) orelse return error.ShapeOverflow;
        if (expected != t.payload.len) return error.PayloadLengthMismatch;

        const begin = cur_off;
        const end = cur_off + expected;
        cur_off = end;

        try json_hdr.append(allocator, ',');
        try appendJsonStr(allocator, &json_hdr, t.name);
        try json_hdr.appendSlice(allocator, ":{\"dtype\":");
        try appendJsonStr(allocator, &json_hdr, t.dtype.name());
        try json_hdr.appendSlice(allocator, ",\"shape\":[");
        for (t.shape, 0..) |dim, idx| {
            if (idx > 0) try json_hdr.append(allocator, ',');
            try appendU64Dec(allocator, &json_hdr, dim);
        }
        try json_hdr.appendSlice(allocator, "],\"data_offsets\":[");
        try appendU64Dec(allocator, &json_hdr, begin);
        try json_hdr.append(allocator, ',');
        try appendU64Dec(allocator, &json_hdr, end);
        try json_hdr.appendSlice(allocator, "]}");
    }
    try json_hdr.append(allocator, '}');

    // Pad JSON header with spaces (' ') to 8-byte alignment per SafeTensors spec
    const rem = json_hdr.items.len & 7;
    if (rem != 0) {
        const pad = 8 - rem;
        for (0..pad) |_| {
            try json_hdr.append(allocator, ' ');
        }
    }

    const hdr_len: u64 = json_hdr.items.len;
    const total_len: usize = 8 + json_hdr.items.len + @as(usize, @intCast(cur_off));
    const img = try allocator.alloc(u8, total_len);

    std.mem.writeInt(u64, img[0..8], hdr_len, .little);
    @memcpy(img[8 .. 8 + json_hdr.items.len], json_hdr.items);

    var data_pos: usize = 8 + json_hdr.items.len;
    for (tensors) |t| {
        if (t.payload.len > 0) {
            @memcpy(img[data_pos .. data_pos + t.payload.len], t.payload);
            data_pos += t.payload.len;
        }
    }

    return img;
}
