const std = @import("std");
const st = @import("safetensors.zig");
const val = @import("validator.zig");

var g_arena_buf: [2 * 1024 * 1024]u8 = undefined;

fn expectValidateError(
    allocator: std.mem.Allocator,
    json_str: []const u8,
    data_len: usize,
    expected_err: val.ValidateError,
) bool {
    const rem = json_str.len & 7;
    const pad = if (rem == 0) 0 else 8 - rem;
    const hdr_len = json_str.len + pad;
    const buf = allocator.alloc(u8, 8 + hdr_len + data_len) catch return false;
    std.mem.writeInt(u64, buf[0..8], hdr_len, .little);
    @memcpy(buf[8 .. 8 + json_str.len], json_str);
    if (pad > 0) @memset(buf[8 + json_str.len .. 8 + hdr_len], ' ');
    if (data_len > 0) @memset(buf[8 + hdr_len ..], 0x42);

    if (val.validateSafeTensorsBuffer(allocator, buf)) |_| {
        return false;
    } else |err| {
        return err == expected_err;
    }
}

fn runKAT(allocator: std.mem.Allocator) !u64 {
    // 1. Valid multi-dtype SafeTensors including 0-D scalar and 0-element tensor
    var p0: [8]u8 = .{ 1, 2, 3, 4, 5, 6, 7, 8 }; // I64 scalar ()
    var p1: [16]u8 = .{ 0x10, 0x20, 0x30, 0x40, 0x50, 0x60, 0x70, 0x80, 1, 2, 3, 4, 5, 6, 7, 8 }; // F32 [2,2]
    var p2: [4]u8 = .{ 1, 0, 1, 1 }; // BOOL [4]
    const specs = [_]st.TensorSpec{
        .{ .name = "scalar_step", .dtype = .I64, .shape = &.{}, .payload = &p0 },
        .{ .name = "empty_buf", .dtype = .F16, .shape = &.{ 0, 4 }, .payload = &.{} },
        .{ .name = "proj.weight", .dtype = .F32, .shape = &.{ 2, 2 }, .payload = &p1 },
        .{ .name = "mask", .dtype = .BOOL, .shape = &.{4}, .payload = &p2 },
    };
    const img = try st.buildSafeTensorsImage(allocator, &specs, "pt", "kat-0");
    const rep = try val.validateSafeTensorsBuffer(allocator, img);
    if (rep.tensor_count != 4 or rep.total_data_bytes != 28 or (rep.header_len & 7) != 0) {
        return 0xDEAD0101;
    }

    // 2. Negative validation tests: overlapping, gap/hole, shape mismatch, inverted offsets, oversized header
    if (!expectValidateError(
        allocator,
        "{\"a\":{\"dtype\":\"F32\",\"shape\":[4],\"data_offsets\":[0,16]},\"b\":{\"dtype\":\"F32\",\"shape\":[4],\"data_offsets\":[8,24]}}",
        24,
        error.NonContiguousOrOverlapping,
    )) return 0xDEAD0102;

    if (!expectValidateError(
        allocator,
        "{\"a\":{\"dtype\":\"F32\",\"shape\":[4],\"data_offsets\":[0,16]},\"b\":{\"dtype\":\"F32\",\"shape\":[4],\"data_offsets\":[24,40]}}",
        40,
        error.NonContiguousOrOverlapping,
    )) return 0xDEAD0103;

    if (!expectValidateError(
        allocator,
        "{\"a\":{\"dtype\":\"F32\",\"shape\":[4,4],\"data_offsets\":[0,32]}}",
        32,
        error.ShapeBytesMismatch,
    )) return 0xDEAD0104;

    if (!expectValidateError(
        allocator,
        "{\"a\":{\"dtype\":\"U8\",\"shape\":[8],\"data_offsets\":[16,8]}}",
        16,
        error.IntervalInverted,
    )) return 0xDEAD0105;

    var huge_hdr: [16]u8 = undefined;
    std.mem.writeInt(u64, huge_hdr[0..8], st.MAX_HEADER_SIZE + 8, .little);
    @memset(huge_hdr[8..], '{');
    if (val.validateSafeTensorsBuffer(allocator, &huge_hdr)) |_| {
        return 0xDEAD0106;
    } else |err| {
        if (err != error.HeaderTooLarge) return 0xDEAD0107;
    }

    return 0;
}

const ALL_DTYPES = [_]st.Dtype{
    .BF16, .F16, .F32, .F8_E4M3, .F8_E5M2, .I32, .I64, .BOOL, .U8, .I16,
};

fn runWorkload(allocator: std.mem.Allocator) !u64 {
    const kat_err = try runKAT(allocator);
    if (kat_err != 0) return kat_err;

    var prng = std.Random.DefaultPrng.init(0xA5A5F0F012345678);
    const rand = prng.random();
    var hasher = std.hash.Fnv1a_64.init();

    const SHARDS = 3;
    const TENSORS_PER_SHARD = 64;

    for (0..SHARDS) |shard_idx| {
        const specs = try allocator.alloc(st.TensorSpec, TENSORS_PER_SHARD);
        for (0..TENSORS_PER_SHARD) |t_idx| {
            const r = rand.int(u64);
            const dtype = ALL_DTYPES[(t_idx + shard_idx * 3) % ALL_DTYPES.len];
            const d0: u64 = 4 + (r & 7);
            const d1: u64 = 4 + ((r >> 4) & 7);
            const shape = try allocator.alloc(u64, 2);
            shape[0] = d0;
            shape[1] = d1;

            const nbytes: usize = @intCast(d0 * d1 * dtype.byteSize());
            const payload = try allocator.alloc(u8, nbytes);
            for (0..nbytes) |b| {
                payload[b] = @truncate((r >> @intCast((b & 7) * 8)) ^ (b * 29 + t_idx));
            }

            // Deliberately permute layer naming order so JSON keys & sort order diverge
            const perm_id = (t_idx * 17 + 5) % TENSORS_PER_SHARD;
            const name_buf = try allocator.alloc(u8, 48);
            const tname = std.fmt.bufPrint(name_buf, "model.layers.{d}.attn.proj_{d}.weight", .{ perm_id, shard_idx }) catch unreachable;

            specs[t_idx] = .{
                .name = tname,
                .dtype = dtype,
                .shape = shape,
                .payload = payload,
            };
        }

        var shard_tag_buf: [16]u8 = undefined;
        const shard_tag = std.fmt.bufPrint(&shard_tag_buf, "shard-{d}-of-3", .{shard_idx + 1}) catch unreachable;

        const img = try st.buildSafeTensorsImage(allocator, specs, "pt", shard_tag);
        const rep = try val.validateSafeTensorsBuffer(allocator, img);
        if (rep.tensor_count != TENSORS_PER_SHARD or (rep.header_len & 7) != 0) {
            return 0xDEAD0201;
        }

        var out_bytes: [24]u8 = undefined;
        std.mem.writeInt(u64, out_bytes[0..8], rep.header_len, .little);
        std.mem.writeInt(u64, out_bytes[8..16], rep.total_data_bytes, .little);
        std.mem.writeInt(u64, out_bytes[16..24], rep.payload_digest, .little);
        hasher.update(&out_bytes);
    }

    return hasher.final();
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    return runWorkload(fba.allocator()) catch 0xDEADFFFF;
}
