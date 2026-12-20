const std = @import("std");
const vs = @import("varint_simd.zig");
const pb = @import("proto_batch.zig");

var g_arena_buf: [512 * 1024]u8 = undefined;

fn runKAT() u64 {
    // 1. Protobuf spec vectors: 1 -> [0x01], 150 -> [0x96, 0x01], 300 -> [0xAC, 0x02]
    var buf: [32]u8 = undefined;
    if ((vs.encodeVarint64(&buf, 1) orelse 0) != 1 or buf[0] != 0x01) return 0xDEAD0101;
    if ((vs.encodeVarint64(&buf, 150) orelse 0) != 2 or buf[0] != 0x96 or buf[1] != 0x01) return 0xDEAD0102;
    if ((vs.encodeVarint64(&buf, 300) orelse 0) != 2 or buf[0] != 0xAC or buf[1] != 0x02) return 0xDEAD0103;

    // 2. Negative int64 (10-byte 2's complement) & ZigZag sint64 (-1 -> 1)
    if (vs.zigzagEncode64(-1) != 1 or vs.zigzagDecode64(1) != -1) return 0xDEAD0104;
    const neg1: u64 = @bitCast(@as(i64, -1));
    const n10 = vs.encodeVarint64(&buf, neg1) orelse 0;
    if (n10 != 10 or buf[9] != 0x01) return 0xDEAD0105;

    // 3. Mixed-width batch SIMD vs Scalar cross-check
    const mixed = [_]u64{
        0, 1, 127, 128, 16383, 16384, 2097151, 2097152,
        268435455, 268435456, 0x1_0000_0000, 0xFFFF_FFFF_FFFF_FFFF,
        42, 99, 100000, 7, 13, 2500000, 3, 1999999999999,
    };
    var stream: [256]u8 = undefined;
    var spos: usize = 0;
    for (mixed) |v| {
        spos += vs.encodeVarint64(stream[spos..], v) orelse return 0xDEAD0106;
    }

    var simd_out: [32]u64 = undefined;
    var scal_out: [32]u64 = undefined;
    const rs = vs.decodeVarintBatchSimd(stream[0..spos], &simd_out);
    const rc = vs.decodeVarintBatchScalar(stream[0..spos], &scal_out);
    if (!rs.ok or !rc.ok or rs.count != mixed.len or rc.count != mixed.len) return 0xDEAD0107;
    for (0..mixed.len) |i| {
        if (simd_out[i] != mixed[i] or scal_out[i] != mixed[i]) return 0xDEAD0108;
    }

    // 4. Reject overlong (>10 byte) malformed varint
    const bad = [_]u8{ 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01 };
    const rbad = vs.decodeVarintBatchSimd(&bad, &simd_out);
    if (rbad.ok) return 0xDEAD0109;

    return 0;
}

fn runWorkload(allocator: std.mem.Allocator) !u64 {
    const kat_err = runKAT();
    if (kat_err != 0) return kat_err;

    var wire: std.ArrayListUnmanaged(u8) = .empty;
    var prng = std.Random.DefaultPrng.init(0x9E3779B97F4A7C15);
    const rand = prng.random();

    const BATCH_COUNT = 16;
    const VALS_PER_FIELD = 128;

    const expected_vals = try allocator.alloc(i64, BATCH_COUNT * 3 * VALS_PER_FIELD);
    var exp_cursor: usize = 0;

    for (0..BATCH_COUNT) |b| {
        var f1: [VALS_PER_FIELD]i64 = undefined; // small/medium uint64 (exercises 1B fast-path + 2-4B LUT)
        var f2: [VALS_PER_FIELD]i64 = undefined; // signed ZigZag sint64 deltas
        var f3: [VALS_PER_FIELD]i64 = undefined; // mixed full 64-bit + negative int64

        for (0..VALS_PER_FIELD) |k| {
            const r = rand.int(u64);
            // Bias field 1 in even batches toward <128 to exercise 16-byte all-1B SIMD fast-path
            if ((b & 3) == 0) {
                f1[k] = @intCast(r & 0x7F);
            } else {
                const shift: u5 = @intCast((k & 3) * 7);
                f1[k] = @intCast((r & 0xFFFFFFF) >> shift);
            }

            const delta: i64 = @as(i64, @intCast(r & 0xFFFFF)) - 524288;
            f2[k] = delta;

            if ((k % 5) == 0) {
                f3[k] = -@as(i64, @intCast((r & 0xFFFFFFFF) + 1));
            } else {
                f3[k] = @intCast(r & 0x00FF_FFFF_FFFF_FFFF);
            }

            expected_vals[exp_cursor + k] = f1[k];
            expected_vals[exp_cursor + VALS_PER_FIELD + k] = f2[k];
            expected_vals[exp_cursor + 2 * VALS_PER_FIELD + k] = f3[k];
        }
        exp_cursor += 3 * VALS_PER_FIELD;

        try pb.encodePackedField(allocator, 1, .uint64_packed, &f1, &wire);
        try pb.encodePackedField(allocator, 2, .sint64_packed, &f2, &wire);
        try pb.encodePackedField(allocator, 3, .int64_packed, &f3, &wire);
    }

    // Decode all packed Protobuf fields with SIMD128 batch decoder & verify against scalar decoder
    const simd_dec = try allocator.alloc(u64, VALS_PER_FIELD);
    const scal_dec = try allocator.alloc(u64, VALS_PER_FIELD);

    var hasher = std.hash.Fnv1a_64.init();
    var pos: usize = 0;
    var field_idx: usize = 0;

    while (pos < wire.items.len) {
        const pf = pb.readNextLengthDelimitedField(wire.items, pos) orelse return 0xDEAD0201;
        pos = pf.next_offset;

        const rs = vs.decodeVarintBatchSimd(pf.payload, simd_dec);
        const rc = vs.decodeVarintBatchScalar(pf.payload, scal_dec);
        if (!rs.ok or !rc.ok or rs.count != VALS_PER_FIELD or rc.count != VALS_PER_FIELD) {
            return 0xDEAD0202;
        }

        const batch_base = (field_idx / 3) * (3 * VALS_PER_FIELD);
        const which = field_idx % 3;
        const exp_slice = expected_vals[batch_base + which * VALS_PER_FIELD ..][0..VALS_PER_FIELD];

        for (0..VALS_PER_FIELD) |k| {
            if (simd_dec[k] != scal_dec[k]) return 0xDEAD0203;
            const decoded_i64: i64 = switch (pf.field_num) {
                1, 3 => @bitCast(simd_dec[k]),
                2 => vs.zigzagDecode64(simd_dec[k]),
                else => return 0xDEAD0204,
            };
            if (decoded_i64 != exp_slice[k]) return 0xDEAD0205;
            var le: [8]u8 = undefined;
            std.mem.writeInt(i64, &le, decoded_i64, .little);
            hasher.update(&le);
        }

        var meta_le: [8]u8 = undefined;
        std.mem.writeInt(u64, &meta_le, (@as(u64, pf.field_num) << 32) | rs.bytes_read, .little);
        hasher.update(&meta_le);
        field_idx += 1;
    }

    if (field_idx != BATCH_COUNT * 3) return 0xDEAD0206;
    return hasher.final();
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    return runWorkload(fba.allocator()) catch 0xDEADFFFF;
}
