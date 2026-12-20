const std = @import("std");
const field = @import("field.zig");

pub const WIDTH: usize = field.WIDTH;
pub const HEIGHT: usize = field.HEIGHT;
pub const TOTAL: usize = field.TOTAL;
pub const TILE: usize = 16;
pub const TILES_X: usize = WIDTH / TILE;
pub const TILES_Y: usize = HEIGHT / TILE;
pub const NUM_TILES: usize = TILES_X * TILES_Y;

/// SZ3 linear-scaling quantizer bin radius (0 reserved for unpredictable outliers).
/// Valid quantized bins lie in [1, 2 * QUANT_RADIUS - 1].
pub const QUANT_RADIUS: i32 = 32768;

pub const Vec4f = @Vector(4, f32);
pub const Vec4i = @Vector(4, i32);

pub const PredictorMode = enum(u8) {
    lorenzo_1st = 0,
    lorenzo_2nd = 1,
};

pub const CompressStats = struct {
    compressed_bytes: usize,
    outlier_count: usize,
    order1_tiles: usize,
    order2_tiles: usize,
    max_abs_err: f32,
    simd_residual_checksum: u64,
    error_violations: usize,
};

pub const CompressedStream = struct {
    tile_modes: []u8,
    bins: []u16,
    outliers: []f32,
    outlier_count: usize,
    packed_bytes: []u8,
    packed_len: usize,
    abs_eb: f32,
};

const PredictFn = *const fn (recon: []const f32, w: usize, y: usize, x: usize) f32;

inline fn loadRecon(recon: []const f32, w: usize, y: usize, x: usize) f32 {
    return recon[y * w + x];
}

/// 1st-order 2D Lorenzo predictor: f(y-1, x) + f(y, x-1) - f(y-1, x-1).
pub fn predictLorenzo1(recon: []const f32, w: usize, y: usize, x: usize) f32 {
    if (y == 0 and x == 0) return 0.0;
    if (y == 0) return loadRecon(recon, w, 0, x - 1);
    if (x == 0) return loadRecon(recon, w, y - 1, 0);
    return loadRecon(recon, w, y - 1, x) +
        loadRecon(recon, w, y, x - 1) -
        loadRecon(recon, w, y - 1, x - 1);
}

/// 2nd-order 2D Lorenzo predictor using 2x2 neighborhood differences.
pub fn predictLorenzo2(recon: []const f32, w: usize, y: usize, x: usize) f32 {
    if (y < 2 or x < 2) {
        return predictLorenzo1(recon, w, y, x);
    }
    const f01 = loadRecon(recon, w, y, x - 1);
    const f02 = loadRecon(recon, w, y, x - 2);
    const f10 = loadRecon(recon, w, y - 1, x);
    const f11 = loadRecon(recon, w, y - 1, x - 1);
    const f12 = loadRecon(recon, w, y - 1, x - 2);
    const f20 = loadRecon(recon, w, y - 2, x);
    const f21 = loadRecon(recon, w, y - 2, x - 1);
    const f22 = loadRecon(recon, w, y - 2, x - 2);

    return 2.0 * f10 - f20 + 2.0 * f01 - f02 - 4.0 * f11 + 2.0 * f21 + 2.0 * f12 - f22;
}

const PREDICTOR_TABLE = [2]PredictFn{
    &predictLorenzo1,
    &predictLorenzo2,
};

/// SIMD128 tile pre-scanner: evaluates 1st-order vs 2nd-order finite-difference
/// residual energy across 4-wide float lanes to choose the optimal Lorenzo order.
fn selectTileModeSimd(src: []const f32, w: usize, ty: usize, tx: usize) PredictorMode {
    const y0 = ty * TILE;
    const x0 = tx * TILE;
    if (y0 < 2 or x0 < 2) {
        return .lorenzo_1st;
    }

    var e1_acc: Vec4f = @splat(0.0);
    var e2_acc: Vec4f = @splat(0.0);

    for (0..TILE) |dy| {
        const y = y0 + dy;
        var dx: usize = 0;
        while (dx < TILE) : (dx += 4) {
            const x = x0 + dx;
            const cur: Vec4f = src[y * w + x ..][0..4].*;
            const up1: Vec4f = src[(y - 1) * w + x ..][0..4].*;
            const up2: Vec4f = src[(y - 2) * w + x ..][0..4].*;
            const lf1: Vec4f = src[y * w + (x - 1) ..][0..4].*;
            const ul1: Vec4f = src[(y - 1) * w + (x - 1) ..][0..4].*;

            const p1 = up1 + lf1 - ul1;
            const r1 = @abs(cur - p1);
            e1_acc += r1;

            const lf2: Vec4f = src[y * w + (x - 2) ..][0..4].*;
            const ul21: Vec4f = src[(y - 2) * w + (x - 1) ..][0..4].*;
            const ul12: Vec4f = src[(y - 1) * w + (x - 2) ..][0..4].*;
            const ul22: Vec4f = src[(y - 2) * w + (x - 2) ..][0..4].*;

            const two: Vec4f = @splat(2.0);
            const four: Vec4f = @splat(4.0);
            const p2 = two * up1 - up2 + two * lf1 - lf2 - four * ul1 + two * ul21 + two * ul12 - ul22;
            const r2 = @abs(cur - p2);
            e2_acc += r2;
        }
    }

    const sum1 = @reduce(.Add, e1_acc);
    const sum2 = @reduce(.Add, e2_acc);
    return if (sum2 < sum1 * 0.96) .lorenzo_2nd else .lorenzo_1st;
}

/// ZigZag encode signed delta around QUANT_RADIUS center, then pack bins using
/// zero-run RLE + variable-length 1/2/3-byte integer framing.
fn packBins(bins: []const u16, dst: []u8) usize {
    var pos: usize = 0;
    var i: usize = 0;
    const n = bins.len;

    while (i < n) {
        const b = bins[i];
        if (b == @as(u16, @intCast(QUANT_RADIUS))) {
            // Run of exact-zero quantization residuals (center bin)
            var run: usize = 1;
            while (i + run < n and bins[i + run] == @as(u16, @intCast(QUANT_RADIUS)) and run < 127) {
                run += 1;
            }
            if (run >= 3) {
                dst[pos] = @intCast(0x80 | run);
                pos += 1;
                i += run;
                continue;
            }
        }

        if (b == 0) {
            // Outlier marker
            dst[pos] = 0x7F;
            pos += 1;
            i += 1;
            continue;
        }

        const signed_q: i32 = @as(i32, b) - QUANT_RADIUS;
        const zz: u32 = @bitCast((signed_q << 1) ^ (signed_q >> 31));
        if (zz < 126) {
            dst[pos] = @intCast(zz);
            pos += 1;
        } else {
            // Escape marker 0x7E + 16-bit little-endian bin
            dst[pos] = 0x7E;
            dst[pos + 1] = @intCast(b & 0xFF);
            dst[pos + 2] = @intCast((b >> 8) & 0xFF);
            pos += 3;
        }
        i += 1;
    }
    return pos;
}

fn unpackBins(packed_bytes: []const u8, packed_len: usize, bins_out: []u16) void {
    var src_pos: usize = 0;
    var dst_pos: usize = 0;
    const n = bins_out.len;

    while (src_pos < packed_len and dst_pos < n) {
        const tag = packed_bytes[src_pos];
        src_pos += 1;

        if ((tag & 0x80) != 0) {
            const run: usize = tag & 0x7F;
            const end = @min(dst_pos + run, n);
            while (dst_pos < end) : (dst_pos += 1) {
                bins_out[dst_pos] = @intCast(QUANT_RADIUS);
            }
        } else if (tag == 0x7F) {
            bins_out[dst_pos] = 0;
            dst_pos += 1;
        } else if (tag == 0x7E) {
            const lo: u16 = packed_bytes[src_pos];
            const hi: u16 = packed_bytes[src_pos + 1];
            src_pos += 2;
            bins_out[dst_pos] = lo | (hi << 8);
            dst_pos += 1;
        } else {
            const zz: u32 = tag;
            const signed_q: i32 = @as(i32, @bitCast(zz >> 1)) ^ -@as(i32, @intCast(zz & 1));
            bins_out[dst_pos] = @intCast(signed_q + QUANT_RADIUS);
            dst_pos += 1;
        }
    }
}

pub fn compress2D(
    src: []const f32,
    recon: []f32,
    stream: *CompressedStream,
    abs_eb: f32,
) CompressStats {
    stream.abs_eb = abs_eb;
    stream.outlier_count = 0;

    const step: f32 = 2.0 * abs_eb;
    const inv_step: f32 = 1.0 / step;
    const max_diff: f32 = @as(f32, @floatFromInt(QUANT_RADIUS - 2)) * step;

    var order1_tiles: usize = 0;
    var order2_tiles: usize = 0;

    // 1. Tile mode selection using SIMD128 residual scanner
    for (0..TILES_Y) |ty| {
        for (0..TILES_X) |tx| {
            const mode = selectTileModeSimd(src, WIDTH, ty, tx);
            stream.tile_modes[ty * TILES_X + tx] = @intFromEnum(mode);
            if (mode == .lorenzo_1st) {
                order1_tiles += 1;
            } else {
                order2_tiles += 1;
            }
        }
    }

    // 2. Tile-by-tile predictive quantization using reconstructed neighbors
    for (0..TILES_Y) |ty| {
        for (0..TILES_X) |tx| {
            const mode_idx = stream.tile_modes[ty * TILES_X + tx] & 1;
            const pred_fn = PREDICTOR_TABLE[mode_idx];
            const y0 = ty * TILE;
            const x0 = tx * TILE;

            for (0..TILE) |dy| {
                const y = y0 + dy;
                for (0..TILE) |dx| {
                    const x = x0 + dx;
                    const idx = y * WIDTH + x;
                    const orig = src[idx];
                    const pred = pred_fn(recon, WIDTH, y, x);
                    const diff = orig - pred;

                    var quantized_ok = false;
                    if (std.math.isFinite(diff) and @abs(diff) <= max_diff) {
                        const q_f = @round(diff * inv_step);
                        if (q_f > @as(f32, @floatFromInt(-QUANT_RADIUS + 1)) and
                            q_f < @as(f32, @floatFromInt(QUANT_RADIUS - 1)))
                        {
                            const q_i: i32 = @intFromFloat(q_f);
                            const rec_val = pred + @as(f32, @floatFromInt(q_i)) * step;
                            if (@abs(rec_val - orig) <= abs_eb) {
                                stream.bins[idx] = @intCast(q_i + QUANT_RADIUS);
                                recon[idx] = rec_val;
                                quantized_ok = true;
                            }
                        }
                    }

                    if (!quantized_ok) {
                        stream.bins[idx] = 0;
                        stream.outliers[stream.outlier_count] = orig;
                        stream.outlier_count += 1;
                        recon[idx] = orig;
                    }
                }
            }
        }
    }

    stream.packed_len = packBins(stream.bins, stream.packed_bytes);
    const total_bytes = stream.tile_modes.len + stream.packed_len + stream.outlier_count * 4;

    return .{
        .compressed_bytes = total_bytes,
        .outlier_count = stream.outlier_count,
        .order1_tiles = order1_tiles,
        .order2_tiles = order2_tiles,
        .max_abs_err = 0.0,
        .simd_residual_checksum = 0,
        .error_violations = 0,
    };
}

pub fn decompress2D(
    stream: *const CompressedStream,
    bins_scratch: []u16,
    out_recon: []f32,
) void {
    unpackBins(stream.packed_bytes, stream.packed_len, bins_scratch);

    const step: f32 = 2.0 * stream.abs_eb;
    var out_idx: usize = 0;

    for (0..TILES_Y) |ty| {
        for (0..TILES_X) |tx| {
            const mode_idx = stream.tile_modes[ty * TILES_X + tx] & 1;
            const pred_fn = PREDICTOR_TABLE[mode_idx];
            const y0 = ty * TILE;
            const x0 = tx * TILE;

            for (0..TILE) |dy| {
                const y = y0 + dy;
                for (0..TILE) |dx| {
                    const x = x0 + dx;
                    const idx = y * WIDTH + x;
                    const bin = bins_scratch[idx];
                    if (bin == 0) {
                        out_recon[idx] = stream.outliers[out_idx];
                        out_idx += 1;
                    } else {
                        const pred = pred_fn(out_recon, WIDTH, y, x);
                        const q_i: i32 = @as(i32, bin) - QUANT_RADIUS;
                        out_recon[idx] = pred + @as(f32, @floatFromInt(q_i)) * step;
                    }
                }
            }
        }
    }
}

/// SIMD128 residual & error-bound verifier across 4-wide float lanes.
/// Checks strict `|orig - recon| <= abs_eb` and quantizes residuals into
/// fixed-point i32x4 lanes for deterministic checksum accumulation.
pub fn scanResidualsSimd(
    orig: []const f32,
    recon: []const f32,
    abs_eb: f32,
    stats: *CompressStats,
) void {
    var max_v: Vec4f = @splat(0.0);
    const eb_v: Vec4f = @splat(abs_eb + 1e-7);
    const scale_v: Vec4f = @splat(16384.0);
    const lo_v: Vec4f = @splat(-32768.0);
    const hi_v: Vec4f = @splat(32768.0);
    var hash_acc: u64 = 0xCBF29CE484222325;
    var violations: usize = 0;

    var i: usize = 0;
    while (i + 4 <= orig.len) : (i += 4) {
        const o: Vec4f = orig[i..][0..4].*;
        const r: Vec4f = recon[i..][0..4].*;
        const err = @abs(o - r);
        max_v = @max(max_v, err);

        const bad_mask = err > eb_v;
        if (@reduce(.Or, bad_mask)) {
            inline for (0..4) |lane| {
                if (err[lane] > abs_eb + 1e-7) {
                    violations += 1;
                }
            }
        }

        const scaled = @min(@max((o - r) * scale_v, lo_v), hi_v);
        const qi: Vec4i = @intFromFloat(scaled);
        inline for (0..4) |lane| {
            const lane_u: u32 = @bitCast(qi[lane]);
            hash_acc = (hash_acc ^ lane_u) *% 0x100000001B3;
        }
    }

    stats.max_abs_err = @reduce(.Max, max_v);
    stats.error_violations = violations;
    stats.simd_residual_checksum = hash_acc;
}
