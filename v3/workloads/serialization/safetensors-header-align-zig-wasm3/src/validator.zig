const std = @import("std");
const st = @import("safetensors.zig");

pub const TensorInterval = struct {
    name: []const u8,
    dtype: st.Dtype,
    begin: u64,
    end: u64,
    shape_product_bytes: u64,
};

pub const ValidationReport = struct {
    header_len: u64,
    tensor_count: usize,
    total_data_bytes: u64,
    payload_digest: u64,
};

fn hashFloatFamily(bytes: []const u8) u64 {
    var h: u64 = 14695981039346656037;
    var i: usize = 0;
    while (i + 4 <= bytes.len) : (i += 4) {
        const w = std.mem.readInt(u32, bytes[i..][0..4], .little);
        h = (h ^ w) *% 1099511628211;
    }
    while (i < bytes.len) : (i += 1) {
        h = (h ^ bytes[i]) *% 1099511628211;
    }
    return h;
}

fn hashIntFamily(bytes: []const u8) u64 {
    var h: u64 = 0x517cc1b727220a95;
    for (bytes) |b| {
        h = (h ^ b) *% 0x9e3779b97f4a7c15;
    }
    return h;
}

fn hashSmallFamily(bytes: []const u8) u64 {
    var h: u64 = 0x243f6a8885a308d3;
    for (bytes, 0..) |b, idx| {
        h ^= @as(u64, b) << @intCast((idx & 7) * 8);
        h *%= 1099511628211;
    }
    return h;
}

// Reference-types dispatch table by dtype family
const DTYPE_HASHERS = [_]*const fn ([]const u8) u64{
    hashSmallFamily, // 0: 1-byte / bool / f8
    hashFloatFamily, // 1: f16 / bf16 / f32 / f64
    hashIntFamily,   // 2: i16 / u16 / i32 / u32 / i64 / u64
};

fn hasherIndexForDtype(d: st.Dtype) usize {
    return switch (d) {
        .BOOL, .U8, .I8, .F8_E4M3, .F8_E5M2 => 0,
        .F16, .BF16, .F32, .F64 => 1,
        .I16, .U16, .I32, .U32, .I64, .U64 => 2,
    };
}

fn intervalLessThan(_: void, a: TensorInterval, b: TensorInterval) bool {
    if (a.begin != b.begin) return a.begin < b.begin;
    return a.end < b.end;
}

pub const ValidateError = error{
    TruncatedHeader,
    HeaderTooLarge,
    UnalignedHeader,
    InvalidJson,
    InvalidMetadata,
    InvalidTensorEntry,
    UnknownDtype,
    ShapeOverflow,
    IntervalInverted,
    ShapeBytesMismatch,
    NonZeroStartOffset,
    NonContiguousOrOverlapping,
    DataSizeMismatch,
    OutOfMemory,
};

pub fn validateSafeTensorsBuffer(
    allocator: std.mem.Allocator,
    file_bytes: []const u8,
) ValidateError!ValidationReport {
    if (file_bytes.len < 8) return error.TruncatedHeader;

    const header_len = std.mem.readInt(u64, file_bytes[0..8], .little);
    if (header_len > st.MAX_HEADER_SIZE) return error.HeaderTooLarge;
    if ((header_len & 7) != 0) return error.UnalignedHeader;

    const header_len_usize = std.math.cast(usize, header_len) orelse return error.HeaderTooLarge;
    if (8 + header_len_usize > file_bytes.len) return error.TruncatedHeader;

    const json_slice = std.mem.trimEnd(u8, file_bytes[8 .. 8 + header_len_usize], " \t\r\n");
    if (json_slice.len == 0 or json_slice[0] != '{') return error.InvalidJson;

    var parsed = std.json.parseFromSlice(std.json.Value, allocator, json_slice, .{}) catch {
        return error.InvalidJson;
    };
    defer parsed.deinit();

    if (parsed.value != .object) return error.InvalidJson;
    const root_obj = parsed.value.object;

    var intervals: std.ArrayListUnmanaged(TensorInterval) = .empty;
    var shape_buf: [8]u64 = undefined;

    var it = root_obj.iterator();
    while (it.next()) |entry| {
        const key = entry.key_ptr.*;
        const val = entry.value_ptr.*;

        if (std.mem.eql(u8, key, "__metadata__")) {
            if (val != .object) return error.InvalidMetadata;
            var mit = val.object.iterator();
            while (mit.next()) |me| {
                if (me.value_ptr.* != .string) return error.InvalidMetadata;
            }
            continue;
        }

        if (val != .object) return error.InvalidTensorEntry;
        const tobj = val.object;

        const dtype_val = tobj.get("dtype") orelse return error.InvalidTensorEntry;
        if (dtype_val != .string) return error.InvalidTensorEntry;
        const dtype = st.Dtype.fromString(dtype_val.string) orelse return error.UnknownDtype;

        const shape_val = tobj.get("shape") orelse return error.InvalidTensorEntry;
        if (shape_val != .array) return error.InvalidTensorEntry;
        if (shape_val.array.items.len > shape_buf.len) return error.InvalidTensorEntry;
        for (shape_val.array.items, 0..) |dim_v, idx| {
            if (dim_v != .integer or dim_v.integer < 0) return error.InvalidTensorEntry;
            shape_buf[idx] = @intCast(dim_v.integer);
        }
        const expected_bytes = st.checkedTensorBytes(dtype, shape_buf[0..shape_val.array.items.len]) orelse {
            return error.ShapeOverflow;
        };

        const off_val = tobj.get("data_offsets") orelse return error.InvalidTensorEntry;
        if (off_val != .array or off_val.array.items.len != 2) return error.InvalidTensorEntry;
        const b_v = off_val.array.items[0];
        const e_v = off_val.array.items[1];
        if (b_v != .integer or e_v != .integer or b_v.integer < 0 or e_v.integer < 0) {
            return error.InvalidTensorEntry;
        }
        const begin: u64 = @intCast(b_v.integer);
        const end: u64 = @intCast(e_v.integer);
        if (begin > end) return error.IntervalInverted;
        if (end - begin != expected_bytes) return error.ShapeBytesMismatch;

        try intervals.append(allocator, .{
            .name = key,
            .dtype = dtype,
            .begin = begin,
            .end = end,
            .shape_product_bytes = expected_bytes,
        });
    }

    std.sort.pdq(TensorInterval, intervals.items, {}, intervalLessThan);

    const data_slice = file_bytes[8 + header_len_usize ..];
    var cursor: u64 = 0;
    var digest: u64 = 14695981039346656037;

    for (intervals.items, 0..) |iv, idx| {
        if (idx == 0 and iv.begin != 0) return error.NonZeroStartOffset;
        if (iv.begin != cursor) return error.NonContiguousOrOverlapping;
        cursor = iv.end;

        const b_u = std.math.cast(usize, iv.begin) orelse return error.DataSizeMismatch;
        const e_u = std.math.cast(usize, iv.end) orelse return error.DataSizeMismatch;
        if (e_u > data_slice.len) return error.DataSizeMismatch;

        const hasher = DTYPE_HASHERS[hasherIndexForDtype(iv.dtype)];
        const th = hasher(data_slice[b_u..e_u]);
        digest = (digest ^ th ^ iv.begin ^ (iv.end << 16)) *% 1099511628211;
    }

    if (cursor != data_slice.len) return error.DataSizeMismatch;

    return .{
        .header_len = header_len,
        .tensor_count = intervals.items.len,
        .total_data_bytes = cursor,
        .payload_digest = digest,
    };
}
