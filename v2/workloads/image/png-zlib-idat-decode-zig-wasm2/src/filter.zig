const types = @import("png_types.zig");

pub inline fn paethPredictor(a: u8, b: u8, c: u8) u8 {
    const ai: i32 = a;
    const bi: i32 = b;
    const ci: i32 = c;
    const p = ai + bi - ci;
    const pa = if (p >= ai) p - ai else ai - p;
    const pb = if (p >= bi) p - bi else bi - p;
    const pc = if (p >= ci) p - ci else ci - p;
    if (pa <= pb and pa <= pc) return a;
    if (pb <= pc) return b;
    return c;
}

/// Reverse one PNG scanline filter in-place on `curr`, using `prev` (all zeroes for row 0).
pub fn unfilterScanline(
    filter: types.FilterType,
    bpp: usize,
    curr: []u8,
    prev: ?[]const u8,
) void {
    const n = curr.len;
    switch (filter) {
        .none => {},
        .sub => {
            for (bpp..n) |i| {
                curr[i] = curr[i] +% curr[i - bpp];
            }
        },
        .up => {
            if (prev) |p| {
                for (0..n) |i| {
                    curr[i] = curr[i] +% p[i];
                }
            }
        },
        .avg => {
            for (0..n) |i| {
                const a: u16 = if (i >= bpp) curr[i - bpp] else 0;
                const b: u16 = if (prev) |p| p[i] else 0;
                curr[i] = curr[i] +% @as(u8, @intCast((a + b) >> 1));
            }
        },
        .paeth => {
            for (0..n) |i| {
                const a: u8 = if (i >= bpp) curr[i - bpp] else 0;
                const b: u8 = if (prev) |p| p[i] else 0;
                const c: u8 = if (i >= bpp and prev != null) prev.?[i - bpp] else 0;
                curr[i] = curr[i] +% paethPredictor(a, b, c);
            }
        },
    }
}

/// Encode one scanline using the minimum-SAD heuristic across all 5 PNG filters.
pub fn filterScanlineAdaptive(
    bpp: usize,
    raw: []const u8,
    prev: ?[]const u8,
    out_with_type: []u8,
    scratch: []u8,
) types.FilterType {
    const n = raw.len;
    var best_filter: types.FilterType = .none;
    var best_sad: u64 = std.math.maxInt(u64);

    inline for ([_]types.FilterType{ .none, .sub, .up, .avg, .paeth }) |ft| {
        var sad: u64 = 0;
        for (0..n) |i| {
            const x = raw[i];
            const a: u8 = if (i >= bpp) raw[i - bpp] else 0;
            const b: u8 = if (prev) |p| p[i] else 0;
            const c: u8 = if (i >= bpp and prev != null) prev.?[i - bpp] else 0;
            const pred: u8 = switch (ft) {
                .none => 0,
                .sub => a,
                .up => b,
                .avg => @intCast((@as(u16, a) + @as(u16, b)) >> 1),
                .paeth => paethPredictor(a, b, c),
            };
            const diff = x -% pred;
            scratch[i] = diff;
            const signed: i8 = @bitCast(diff);
            sad += @intCast(if (signed < 0) -@as(i16, signed) else @as(i16, signed));
        }
        if (sad < best_sad) {
            best_sad = sad;
            best_filter = ft;
            out_with_type[0] = @intFromEnum(ft);
            @memcpy(out_with_type[1 .. 1 + n], scratch[0..n]);
        }
    }
    return best_filter;
}

const std = @import("std");
