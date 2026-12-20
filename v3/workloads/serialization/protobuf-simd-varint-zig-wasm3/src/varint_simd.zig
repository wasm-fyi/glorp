const std = @import("std");

pub const Vec16u8 = @Vector(16, u8);
pub const Vec16i8 = @Vector(16, i8);
pub const Vec4u32 = @Vector(4, u32);

extern fn @"llvm.wasm.swizzle"(Vec16i8, Vec16i8) Vec16i8;

pub inline fn wasmSwizzle(tbl: Vec16u8, idx: Vec16u8) Vec16u8 {
    return @bitCast(@"llvm.wasm.swizzle"(@bitCast(tbl), @bitCast(idx)));
}

pub inline fn simdContinuationBitmask(chunk: Vec16u8) u16 {
    const signed: Vec16i8 = @bitCast(chunk);
    const is_neg = signed < @as(Vec16i8, @splat(0));
    return @bitCast(is_neg);
}

pub const LutEntry = struct {
    consumed: u8,
    count: u8,
    swizzle: [16]u8,
};

// 256-entry LUT keyed on low 8 continuation bits (bytes 0..7).
// Extracts up to 4 complete 1..4-byte varints whose terminators lie in bits 0..7.
pub const GATHER_LUT: [256]LutEntry = blk: {
    @setEvalBranchQuota(100_000);
    var table: [256]LutEntry = undefined;
    for (0..256) |mask| {
        var entry = LutEntry{
            .consumed = 0,
            .count = 0,
            .swizzle = @splat(0x80),
        };
        var pos: usize = 0;
        var v_idx: usize = 0;
        while (v_idx < 4 and pos < 8) {
            const start = pos;
            var len: usize = 0;
            var found_end = false;
            while (pos < 8) {
                const is_cont = ((mask >> @intCast(pos)) & 1) != 0;
                pos += 1;
                len += 1;
                if (!is_cont) {
                    found_end = true;
                    break;
                }
            }
            if (!found_end or len > 4) {
                // Varint exceeds 4 bytes or extends past byte 7; stop batch here
                pos = start;
                break;
            }
            for (0..len) |k| {
                entry.swizzle[v_idx * 4 + k] = @intCast(start + k);
            }
            v_idx += 1;
        }
        entry.consumed = @intCast(pos);
        entry.count = @intCast(v_idx);
        table[mask] = entry;
    }
    break :blk table;
};

pub const DecodeStatus = struct {
    count: usize,
    bytes_read: usize,
    ok: bool,
};

pub inline fn zigzagEncode64(v: i64) u64 {
    return @bitCast((v << 1) ^ (v >> 63));
}

pub inline fn zigzagDecode64(v: u64) i64 {
    const half: i64 = @bitCast(v >> 1);
    const sign: i64 = -@as(i64, @intCast(v & 1));
    return half ^ sign;
}

pub fn encodeVarint64(dst: []u8, val: u64) ?usize {
    var v = val;
    var i: usize = 0;
    while (v >= 0x80) : (i += 1) {
        if (i >= dst.len) return null;
        dst[i] = @intCast((v & 0x7F) | 0x80);
        v >>= 7;
    }
    if (i >= dst.len) return null;
    dst[i] = @intCast(v);
    return i + 1;
}

pub fn decodeVarint64ScalarOne(src: []const u8) struct { val: u64, len: usize, ok: bool } {
    var out: u64 = 0;
    var shift: u6 = 0;
    var i: usize = 0;
    while (i < 10 and i < src.len) : (i += 1) {
        const b = src[i];
        if (i == 9 and b > 0x01) {
            return .{ .val = 0, .len = 0, .ok = false };
        }
        out |= @as(u64, b & 0x7F) << shift;
        if ((b & 0x80) == 0) {
            return .{ .val = out, .len = i + 1, .ok = true };
        }
        shift +%= 7;
    }
    return .{ .val = 0, .len = 0, .ok = false };
}

pub fn decodeVarintBatchScalar(src: []const u8, out: []u64) DecodeStatus {
    var pos: usize = 0;
    var n: usize = 0;
    while (pos < src.len) {
        if (n >= out.len) return .{ .count = n, .bytes_read = pos, .ok = false };
        const r = decodeVarint64ScalarOne(src[pos..]);
        if (!r.ok) return .{ .count = n, .bytes_read = pos, .ok = false };
        out[n] = r.val;
        pos += r.len;
        n += 1;
    }
    return .{ .count = n, .bytes_read = pos, .ok = true };
}

// SIMD128 batch decoder using i8x16.bitmask + i8x16.swizzle LUT
pub fn decodeVarintBatchSimd(src: []const u8, out: []u64) DecodeStatus {
    var pos: usize = 0;
    var n: usize = 0;

    const mask_7f: Vec16u8 = @splat(0x7F);
    const mask_lane_lo: Vec4u32 = @splat(0x0000007F);
    const mask_lane_b1: Vec4u32 = @splat(0x00003F80);
    const mask_lane_b2: Vec4u32 = @splat(0x001FC000);
    const mask_lane_b3: Vec4u32 = @splat(0x0FE00000);

    while (pos + 16 <= src.len) {
        const chunk: Vec16u8 = src[pos..][0..16].*;
        const cont_mask: u16 = simdContinuationBitmask(chunk);

        // Ultra-fast path: all 16 bytes are 1-byte varints
        if (cont_mask == 0) {
            if (n + 16 > out.len) return .{ .count = n, .bytes_read = pos, .ok = false };
            const arr: [16]u8 = chunk;
            inline for (0..16) |k| {
                out[n + k] = arr[k];
            }
            pos += 16;
            n += 16;
            continue;
        }

        const lut = &GATHER_LUT[cont_mask & 0xFF];
        if (lut.count > 0) {
            if (n + lut.count > out.len) return .{ .count = n, .bytes_read = pos, .ok = false };

            const swz_idx: Vec16u8 = lut.swizzle;
            const gathered = wasmSwizzle(chunk, swz_idx) & mask_7f;
            const lanes: Vec4u32 = @bitCast(gathered);

            const decoded: Vec4u32 =
                (lanes & mask_lane_lo) |
                ((lanes >> @splat(1)) & mask_lane_b1) |
                ((lanes >> @splat(2)) & mask_lane_b2) |
                ((lanes >> @splat(3)) & mask_lane_b3);

            const vals: [4]u32 = decoded;
            for (0..lut.count) |k| {
                out[n + k] = vals[k];
            }
            pos += lut.consumed;
            n += lut.count;
        } else {
            // 5..10-byte 64-bit varint: decode one via scalar 64-bit path
            if (n >= out.len) return .{ .count = n, .bytes_read = pos, .ok = false };
            const r = decodeVarint64ScalarOne(src[pos..]);
            if (!r.ok) return .{ .count = n, .bytes_read = pos, .ok = false };
            out[n] = r.val;
            pos += r.len;
            n += 1;
        }
    }

    // Scalar tail for remaining < 16 bytes
    while (pos < src.len) {
        if (n >= out.len) return .{ .count = n, .bytes_read = pos, .ok = false };
        const r = decodeVarint64ScalarOne(src[pos..]);
        if (!r.ok) return .{ .count = n, .bytes_read = pos, .ok = false };
        out[n] = r.val;
        pos += r.len;
        n += 1;
    }

    return .{ .count = n, .bytes_read = pos, .ok = true };
}
