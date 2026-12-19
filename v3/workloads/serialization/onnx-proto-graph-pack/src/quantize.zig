const std = @import("std");

/// Per-channel quantization parameters
pub const QuantParams = struct {
    scales: []f32,
    zero_points: []i8,
    rmse: f32,
    max_abs_err: f32,
};

/// Convert IEEE-754 f32 to IEEE-754 binary16 (FP16) with round-to-nearest-even
pub inline fn f32ToF16Bits(x: f32) u16 {
    const bits: u32 = @bitCast(x);
    const sign: u16 = @truncate((bits >> 16) & 0x8000);
    const exp: i32 = @as(i32, @intCast((bits >> 23) & 0xff)) - 127;
    const mant: u32 = bits & 0x7fffff;

    if (exp == 128) {
        // Inf or NaN
        const nan_mant: u16 = if (mant != 0) 0x0200 else 0;
        return sign | 0x7c00 | nan_mant;
    }
    if (exp > 15) {
        // Overflow -> clamp to max finite FP16 (65504.0) to avoid Inf weights
        return sign | 0x7bff;
    }
    if (exp < -24) {
        return sign;
    }
    if (exp < -14) {
        // Subnormal FP16
        const shift: u5 = @intCast(-14 - exp + 13);
        const full_mant = mant | 0x800000;
        const sub: u16 = @truncate(full_mant >> shift);
        return sign | sub;
    }
    // Normal FP16 with round-to-nearest-even
    const h_exp: u16 = @intCast(exp + 15);
    const rounded = mant + 0x1000 + ((mant >> 13) & 1);
    if (rounded >= 0x800000) {
        const next_exp = h_exp + 1;
        if (next_exp >= 31) return sign | 0x7bff;
        return sign | (next_exp << 10);
    }
    return sign | (h_exp << 10) | @as(u16, @truncate(rounded >> 13));
}

/// Convert IEEE-754 binary16 (FP16) back to f32
pub inline fn f16BitsToF32(h: u16) f32 {
    const sign: u32 = @as(u32, h & 0x8000) << 16;
    const exp: u32 = (h >> 10) & 0x1f;
    const mant: u32 = h & 0x03ff;

    if (exp == 0) {
        if (mant == 0) return @bitCast(sign);
        // Subnormal
        var m = mant;
        var e: i32 = -14;
        while ((m & 0x0400) == 0) {
            m <<= 1;
            e -= 1;
        }
        m &= 0x03ff;
        const f_exp: u32 = @intCast(e + 127);
        return @bitCast(sign | (f_exp << 23) | (m << 13));
    }
    if (exp == 31) {
        const f_mant: u32 = if (mant != 0) 0x00400000 else 0;
        return @bitCast(sign | 0x7f800000 | f_mant);
    }
    const f_exp: u32 = (exp + 112) << 23;
    return @bitCast(sign | f_exp | (mant << 13));
}

/// SIMD-accelerated FP32 -> FP16 tensor conversion with error statistics
pub fn quantizeF32ToF16(src: []const f32, dst_bytes: []u8) struct { rmse: f32, checksum: u64 } {
    var sq_err_vec: @Vector(4, f32) = @splat(0.0);
    var i: usize = 0;
    var h: u64 = 0xcbf29ce484222325;

    while (i + 4 <= src.len) : (i += 4) {
        const v: @Vector(4, f32) = .{ src[i], src[i + 1], src[i + 2], src[i + 3] };
        const h0 = f32ToF16Bits(src[i]);
        const h1 = f32ToF16Bits(src[i + 1]);
        const h2 = f32ToF16Bits(src[i + 2]);
        const h3 = f32ToF16Bits(src[i + 3]);

        std.mem.writeInt(u16, dst_bytes[i * 2 ..][0..2], h0, .little);
        std.mem.writeInt(u16, dst_bytes[i * 2 + 2 ..][0..2], h1, .little);
        std.mem.writeInt(u16, dst_bytes[i * 2 + 4 ..][0..2], h2, .little);
        std.mem.writeInt(u16, dst_bytes[i * 2 + 6 ..][0..2], h3, .little);

        const rec: @Vector(4, f32) = .{
            f16BitsToF32(h0),
            f16BitsToF32(h1),
            f16BitsToF32(h2),
            f16BitsToF32(h3),
        };
        const diff = v - rec;
        sq_err_vec += diff * diff;

        const packed64: u64 = @as(u64, h0) |
            (@as(u64, h1) << 16) |
            (@as(u64, h2) << 32) |
            (@as(u64, h3) << 48);
        h = (h ^ packed64) *% 0x100000001b3;
    }

    var sq_err: f32 = sq_err_vec[0] + sq_err_vec[1] + sq_err_vec[2] + sq_err_vec[3];
    while (i < src.len) : (i += 1) {
        const h0 = f32ToF16Bits(src[i]);
        std.mem.writeInt(u16, dst_bytes[i * 2 ..][0..2], h0, .little);
        const diff = src[i] - f16BitsToF32(h0);
        sq_err += diff * diff;
        h = (h ^ @as(u64, h0)) *% 0x100000001b3;
    }

    const rmse = if (src.len > 0) @sqrt(sq_err / @as(f32, @floatFromInt(src.len))) else 0.0;
    return .{ .rmse = rmse, .checksum = h };
}

/// SIMD-accelerated per-channel symmetric INT8 quantization (for ONNX QLinearConv / MatMulInteger)
pub fn quantizePerChannelInt8(
    gpa: std.mem.Allocator,
    src: []const f32,
    out_channels: usize,
    dst_bytes: []u8,
) !QuantParams {
    const ch_size = if (out_channels > 0) src.len / out_channels else src.len;
    const scales = try gpa.alloc(f32, out_channels);
    const zps = try gpa.alloc(i8, out_channels);

    var total_sq_err: f32 = 0.0;
    var max_abs_err: f32 = 0.0;

    for (0..out_channels) |c| {
        const base = c * ch_size;
        const slice = src[base .. base + ch_size];

        // SIMD absmax reduction
        var vmax: @Vector(4, f32) = @splat(0.0);
        var j: usize = 0;
        while (j + 4 <= slice.len) : (j += 4) {
            const v: @Vector(4, f32) = .{ slice[j], slice[j + 1], slice[j + 2], slice[j + 3] };
            const av = @abs(v);
            vmax = @max(vmax, av);
        }
        var amax = @max(@max(vmax[0], vmax[1]), @max(vmax[2], vmax[3]));
        while (j < slice.len) : (j += 1) {
            amax = @max(amax, @abs(slice[j]));
        }

        const scale: f32 = if (amax > 1e-8) amax / 127.0 else 1.0 / 127.0;
        const inv_scale: f32 = 1.0 / scale;
        scales[c] = scale;
        zps[c] = 0;

        // Quantize and measure reconstruction error with SIMD
        const inv_v: @Vector(4, f32) = @splat(inv_scale);
        const scale_v: @Vector(4, f32) = @splat(scale);
        const lo_v: @Vector(4, f32) = @splat(-127.0);
        const hi_v: @Vector(4, f32) = @splat(127.0);
        var sq_v: @Vector(4, f32) = @splat(0.0);

        j = 0;
        while (j + 4 <= slice.len) : (j += 4) {
            const v: @Vector(4, f32) = .{ slice[j], slice[j + 1], slice[j + 2], slice[j + 3] };
            const scaled = @min(hi_v, @max(lo_v, @round(v * inv_v)));
            const q0: i8 = @intFromFloat(scaled[0]);
            const q1: i8 = @intFromFloat(scaled[1]);
            const q2: i8 = @intFromFloat(scaled[2]);
            const q3: i8 = @intFromFloat(scaled[3]);

            dst_bytes[base + j] = @bitCast(q0);
            dst_bytes[base + j + 1] = @bitCast(q1);
            dst_bytes[base + j + 2] = @bitCast(q2);
            dst_bytes[base + j + 3] = @bitCast(q3);

            const rec = scaled * scale_v;
            const diff = @abs(v - rec);
            sq_v += diff * diff;
            max_abs_err = @max(max_abs_err, @max(@max(diff[0], diff[1]), @max(diff[2], diff[3])));
        }
        total_sq_err += sq_v[0] + sq_v[1] + sq_v[2] + sq_v[3];
        while (j < slice.len) : (j += 1) {
            const qf = @min(@as(f32, 127.0), @max(@as(f32, -127.0), @round(slice[j] * inv_scale)));
            const qi: i8 = @intFromFloat(qf);
            dst_bytes[base + j] = @bitCast(qi);
            const diff = @abs(slice[j] - qf * scale);
            total_sq_err += diff * diff;
            max_abs_err = @max(max_abs_err, diff);
        }
    }

    const rmse = if (src.len > 0) @sqrt(total_sq_err / @as(f32, @floatFromInt(src.len))) else 0.0;
    return .{
        .scales = scales,
        .zero_points = zps,
        .rmse = rmse,
        .max_abs_err = max_abs_err,
    };
}
