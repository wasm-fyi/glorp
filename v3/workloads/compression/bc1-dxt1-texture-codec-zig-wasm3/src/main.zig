const std = @import("std");
const bc1 = @import("bc1.zig");

var heap_buf: [512 * 1024]u8 = undefined;

fn fnv1a64(h_in: u64, v: u64) u64 {
    var h = h_in;
    var w = v;
    for (0..8) |_| {
        h ^= (w & 0xFF);
        h *%= 1099511628211;
        w >>= 8;
    }
    return h;
}

fn fillOpaqueTexture(tex: []u8, width: usize, height: usize) void {
    for (0..height) |y| {
        for (0..width) |x| {
            const idx = (y * width + x) * 4;
            const fx: i32 = @intCast(x);
            const fy: i32 = @intCast(y);
            const dx = fx - 32;
            const dy = fy - 32;
            const rad = @divTrunc(dx * dx + dy * dy, 16);

            // Multi-regime procedural shading: plasma + normal-like bevel + checker
            var r: i32 = @mod(fx * 5 + fy * 3 + rad, 256);
            const g: i32 = @mod(fx * 2 + fy * 7 - @divTrunc(rad, 2) + 256, 256);
            var b: i32 = @mod((fx ^ fy) * 4 + rad, 256);

            if (((x >> 3) ^ (y >> 3)) & 1 == 1) {
                r = @min(255, r + 32);
                b = @max(0, b - 24);
            }
            tex[idx + 0] = @intCast(std.math.clamp(r, 0, 255));
            tex[idx + 1] = @intCast(std.math.clamp(g, 0, 255));
            tex[idx + 2] = @intCast(std.math.clamp(b, 0, 255));
            tex[idx + 3] = 255;
        }
    }
}

fn fillSpriteTexture(tex: []u8, width: usize, height: usize) void {
    for (0..height) |y| {
        for (0..width) |x| {
            const idx = (y * width + x) * 4;
            const dx: i32 = @as(i32, @intCast(x)) - 16;
            const dy: i32 = @as(i32, @intCast(y)) - 16;
            const d2 = dx * dx + dy * dy;
            if (d2 <= 196) {
                tex[idx + 0] = @intCast(std.math.clamp(200 - @divTrunc(d2, 2), 40, 255));
                tex[idx + 1] = @intCast(std.math.clamp(90 + @as(i32, @intCast(y * 4)), 0, 255));
                tex[idx + 2] = @intCast(std.math.clamp(60 + @as(i32, @intCast(x * 5)), 0, 255));
                tex[idx + 3] = 255;
            } else {
                tex[idx + 0] = 0;
                tex[idx + 1] = 0;
                tex[idx + 2] = 0;
                tex[idx + 3] = 0;
            }
        }
    }
}

fn loadBlockVectors(
    tex: []const u8,
    width: usize,
    bx: usize,
    by: usize,
    vr: *bc1.Vec16i,
    vg: *bc1.Vec16i,
    vb: *bc1.Vec16i,
    va: *bc1.Vec16i,
) void {
    var r_arr: [16]i32 = undefined;
    var g_arr: [16]i32 = undefined;
    var b_arr: [16]i32 = undefined;
    var a_arr: [16]i32 = undefined;
    var k: usize = 0;
    for (0..4) |py| {
        for (0..4) |px| {
            const off = ((by * 4 + py) * width + (bx * 4 + px)) * 4;
            r_arr[k] = tex[off + 0];
            g_arr[k] = tex[off + 1];
            b_arr[k] = tex[off + 2];
            a_arr[k] = tex[off + 3];
            k += 1;
        }
    }
    vr.* = r_arr;
    vg.* = g_arr;
    vb.* = b_arr;
    va.* = a_arr;
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    const w1: usize = 64;
    const h1: usize = 64;
    const tex1 = alloc.alloc(u8, w1 * h1 * 4) catch return 1;
    const dec1 = alloc.alloc(u8, w1 * h1 * 4) catch return 2;
    const blocks1 = alloc.alloc(bc1.Bc1Block, (w1 / 4) * (h1 / 4)) catch return 3;
    fillOpaqueTexture(tex1, w1, h1);

    var hash: u64 = 14695981039346656037;
    var total_sse: u64 = 0;

    for (0..h1 / 4) |by| {
        for (0..w1 / 4) |bx| {
            var vr: bc1.Vec16i = undefined;
            var vg: bc1.Vec16i = undefined;
            var vb: bc1.Vec16i = undefined;
            var va: bc1.Vec16i = undefined;
            loadBlockVectors(tex1, w1, bx, by, &vr, &vg, &vb, &va);

            const blk = bc1.compressBlockOpaque(vr, vg, vb);
            const bidx = by * (w1 / 4) + bx;
            blocks1[bidx] = blk;

            var blk_rgba: [16 * 4]u8 = undefined;
            bc1.decodeBlock(blk, &blk_rgba);

            for (0..4) |py| {
                for (0..4) |px| {
                    const src_off = ((by * 4 + py) * w1 + (bx * 4 + px)) * 4;
                    const p_off = (py * 4 + px) * 4;
                    for (0..4) |c| {
                        dec1[src_off + c] = blk_rgba[p_off + c];
                    }
                    const dr: i32 = @as(i32, tex1[src_off + 0]) - @as(i32, blk_rgba[p_off + 0]);
                    const dg: i32 = @as(i32, tex1[src_off + 1]) - @as(i32, blk_rgba[p_off + 1]);
                    const db: i32 = @as(i32, tex1[src_off + 2]) - @as(i32, blk_rgba[p_off + 2]);
                    total_sse += @intCast(dr * dr + dg * dg + db * db);
                }
            }
            hash = fnv1a64(hash, (@as(u64, blk.c0) << 48) | (@as(u64, blk.c1) << 32) | blk.indices);
        }
    }

    // 1-bit alpha sprite sheet (32x32 -> 8x8 blocks)
    const w2: usize = 32;
    const h2: usize = 32;
    const tex2 = alloc.alloc(u8, w2 * h2 * 4) catch return 4;
    fillSpriteTexture(tex2, w2, h2);

    var alpha_sse: u64 = 0;
    for (0..h2 / 4) |by| {
        for (0..w2 / 4) |bx| {
            var vr: bc1.Vec16i = undefined;
            var vg: bc1.Vec16i = undefined;
            var vb: bc1.Vec16i = undefined;
            var va: bc1.Vec16i = undefined;
            loadBlockVectors(tex2, w2, bx, by, &vr, &vg, &vb, &va);

            const blk = bc1.compressBlockAlpha(vr, vg, vb, va);
            var blk_rgba: [16 * 4]u8 = undefined;
            bc1.decodeBlock(blk, &blk_rgba);

            for (0..4) |py| {
                for (0..4) |px| {
                    const src_off = ((by * 4 + py) * w2 + (bx * 4 + px)) * 4;
                    const p_off = (py * 4 + px) * 4;
                    // Verify alpha punch-through exactness
                    if ((tex2[src_off + 3] >= 128) != (blk_rgba[p_off + 3] == 255)) {
                        return 0xDEAD1000;
                    }
                    if (tex2[src_off + 3] >= 128) {
                        const dr: i32 = @as(i32, tex2[src_off + 0]) - @as(i32, blk_rgba[p_off + 0]);
                        const dg: i32 = @as(i32, tex2[src_off + 1]) - @as(i32, blk_rgba[p_off + 1]);
                        const db: i32 = @as(i32, tex2[src_off + 2]) - @as(i32, blk_rgba[p_off + 2]);
                        alpha_sse += @intCast(dr * dr + dg * dg + db * db);
                    }
                }
            }
            hash = fnv1a64(hash, (@as(u64, blk.c0) << 48) | (@as(u64, blk.c1) << 32) | blk.indices);
        }
    }

    hash = fnv1a64(hash, total_sse);
    hash = fnv1a64(hash, alpha_sse);
    // Sanity check: average per-channel RMSE should be small (< 16)
    if (total_sse > w1 * h1 * 3 * 256) return 0xDEAD2000;
    return hash;
}
