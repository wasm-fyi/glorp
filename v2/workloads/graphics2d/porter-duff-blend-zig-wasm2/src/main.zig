const std = @import("std");
const blend = @import("blend.zig");

const TILE_W: usize = 96;
const TILE_H: usize = 96;
const PIXEL_COUNT: usize = TILE_W * TILE_H;

// Fixed backing buffer reset on every benchmark() call for strict idempotency.
var arena_mem: [512 * 1024]u8 = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn verifyIdentities() bool {
    const s = blend.premultiplyRgba8(.{ .r = 210, .g = 90, .b = 40, .a = 180 });
    const d = blend.premultiplyRgba8(.{ .r = 50, .g = 170, .b = 230, .a = 120 });

    const clr = blend.blendPixel8(.clear, s, d);
    if (@as(u32, @bitCast(clr)) != 0) return false;

    const r_src = blend.blendPixel8(.src, s, d);
    if (@as(u32, @bitCast(r_src)) != @as(u32, @bitCast(s))) return false;

    const r_dst = blend.blendPixel8(.dst, s, d);
    if (@as(u32, @bitCast(r_dst)) != @as(u32, @bitCast(d))) return false;

    const opaque_s = blend.Rgba8{ .r = 200, .g = 100, .b = 50, .a = 255 };
    const over_opaque = blend.blendPixel8(.src_over, opaque_s, d);
    if (@as(u32, @bitCast(over_opaque)) != @as(u32, @bitCast(opaque_s))) return false;

    // Disjoint source and destination under Xor equals Src + Dst
    const s16 = blend.premultiplyRgba16(.{ .r = 40000, .g = 20000, .b = 10000, .a = 32768 });
    const d16_zero = blend.Rgba16{ .r = 0, .g = 0, .b = 0, .a = 0 };
    const xor16 = blend.blendPixel16(.xor, s16, d16_zero);
    if (xor16.r != s16.r or xor16.g != s16.g or xor16.b != s16.b or xor16.a != s16.a) return false;

    // SrcAtop preserves destination alpha exactly (modulo rounding <= 1)
    const atop = blend.blendPixel8(.src_atop, s, d);
    const diff = if (atop.a > d.a) atop.a - d.a else d.a - atop.a;
    if (diff > 1) return false;

    // Unpremultiply round-trip
    const up = blend.unpremultiplyRgba8(s);
    if (up.a != s.a) return false;

    return true;
}

export fn benchmark() u64 {
    if (!verifyIdentities()) return 0xDEAD0001;

    var fba = std.heap.FixedBufferAllocator.init(&arena_mem);
    const alloc = fba.allocator();

    const dst8 = alloc.alloc(blend.Rgba8, PIXEL_COUNT) catch return 0xDEAD0002;
    const src8 = alloc.alloc(blend.Rgba8, TILE_W) catch return 0xDEAD0003;
    const dst16 = alloc.alloc(blend.Rgba16, TILE_W * 32) catch return 0xDEAD0004;
    const src16 = alloc.alloc(blend.Rgba16, TILE_W) catch return 0xDEAD0005;

    var rng: u64 = 0x243f6a8885a308d3;
    for (dst8, 0..) |*px, idx| {
        const y = idx / TILE_W;
        const x = idx % TILE_W;
        const raw = blend.Rgba8{
            .r = @intCast((x * 3 + y) & 0xFF),
            .g = @intCast((y * 2 + 40) & 0xFF),
            .b = @intCast(((x ^ y) * 5) & 0xFF),
            .a = @intCast(64 + ((x + y * 3) % 192)),
        };
        px.* = blend.premultiplyRgba8(raw);
    }

    for (dst16, 0..) |*px, idx| {
        const r = splitmix64(&rng);
        const raw = blend.Rgba16{
            .r = @intCast(r & 0xFFFF),
            .g = @intCast((r >> 16) & 0xFFFF),
            .b = @intCast((r >> 32) & 0xFFFF),
            .a = @intCast(((idx * 7919) % 65536)),
        };
        px.* = blend.premultiplyRgba16(raw);
    }

    // Exercise all 13 Porter-Duff operators over RGBA8 spans across the tile
    for (blend.ALL_OPERATORS, 0..) |op, pass| {
        for (0..TILE_H) |y| {
            for (src8, 0..) |*spx, x| {
                const v = splitmix64(&rng);
                const raw = blend.Rgba8{
                    .r = @intCast((v + x * 7) & 0xFF),
                    .g = @intCast(((v >> 8) + y * 5) & 0xFF),
                    .b = @intCast(((v >> 16) + pass * 19) & 0xFF),
                    .a = @intCast((v >> 24) & 0xFF),
                };
                spx.* = blend.premultiplyRgba8(raw);
            }
            const row = dst8[y * TILE_W .. (y + 1) * TILE_W];
            if ((y & 7) == 0) {
                blend.blendSolidSpan8(op, row, src8[0]);
            } else {
                blend.blendSpan8(op, row, src8);
            }
        }
    }

    // Exercise all 13 Porter-Duff operators over RGBA16 spans
    for (blend.ALL_OPERATORS) |op| {
        for (0..32) |y| {
            for (src16) |*spx| {
                const v = splitmix64(&rng);
                const raw = blend.Rgba16{
                    .r = @intCast(v & 0xFFFF),
                    .g = @intCast((v >> 16) & 0xFFFF),
                    .b = @intCast((v >> 32) & 0xFFFF),
                    .a = @intCast((v >> 48) & 0xFFFF),
                };
                spx.* = blend.premultiplyRgba16(raw);
            }
            const row = dst16[y * TILE_W .. (y + 1) * TILE_W];
            blend.blendSpan16(op, row, src16);
        }
    }

    var hasher = std.hash.Fnv1a_64.init();
    for (dst8) |px| {
        const up = blend.unpremultiplyRgba8(px);
        const packed8 = [4]u8{ px.r, px.g, px.b, px.a };
        const packed_up = [4]u8{ up.r, up.g, up.b, up.a };
        hasher.update(&packed8);
        hasher.update(&packed_up);
    }
    hasher.update(std.mem.sliceAsBytes(dst16));
    return hasher.final();
}
