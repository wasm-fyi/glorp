const std = @import("std");
const ccl = @import("ccl.zig");

var ws: ccl.CclWorkspace = undefined;

fn buildPattern(mask: *[ccl.N]u8, variant: u32) void {
    @memset(mask, 0);
    for (0..ccl.H) |y| {
        for (0..ccl.W) |x| {
            const xi: i32 = @intCast(x);
            const yi: i32 = @intCast(y);
            var fg = false;

            switch (variant) {
                0 => {
                    // Nested U-shapes and interleaved comb teeth (worst-case equivalence merges)
                    const tooth = (@mod(xi, 8) < 2) and (yi >= 8 and yi < 110);
                    const bridge = (yi >= 106 and yi < 110) and (xi >= 8 and xi < 120);
                    const inner_comb = (@mod(xi + 4, 8) < 2) and (yi >= 16 and yi < 96);
                    const top_bar = (yi >= 14 and yi < 18) and (xi >= 12 and xi < 116);
                    fg = tooth or bridge or inner_comb or top_bar;
                },
                1 => {
                    // Broken concentric rings + diagonal bridges
                    const dx = xi - 64;
                    const dy = yi - 64;
                    const r2 = dx * dx + dy * dy;
                    const ring1 = r2 >= 18 * 18 and r2 <= 24 * 24 and (dx > -10 or dy > -10);
                    const ring2 = r2 >= 34 * 34 and r2 <= 40 * 40 and (dx < 12 or dy < 12);
                    const ring3 = r2 >= 48 * 48 and r2 <= 54 * 54 and (@mod(xi + yi, 17) != 0);
                    const diag = (@abs(xi - yi) <= 1) and (xi >= 20 and xi <= 108);
                    fg = ring1 or ring2 or ring3 or diag;
                },
                else => {
                    // Deterministic pseudo-random cellular clusters (40% density)
                    const h = (@as(u32, @intCast(x)) *% 73856093) ^ (@as(u32, @intCast(y)) *% 19349663) ^ 0xA5A55A5A;
                    const mix = (h ^ (h >> 13)) *% 1274126177;
                    fg = ((mix >> 24) & 0xFF) < 104;
                },
            }

            if (fg) mask[y * ccl.W + x] = 1;
        }
    }
}

export fn benchmark() u64 {
    var hasher = std.hash.Fnv1a_64.init();

    for (0..3) |variant| {
        buildPattern(&ws.mask, @intCast(variant));
        const n_regs = ccl.labelConnectedComponents(&ws);

        var count_buf: [8]u8 = undefined;
        std.mem.writeInt(u64, &count_buf, @intCast(n_regs), .little);
        hasher.update(&count_buf);

        for (0..n_regs) |i| {
            const r = ws.regions[i];
            const cx: u32 = @intCast(r.sum_x / r.area);
            const cy: u32 = @intCast(r.sum_y / r.area);
            const packed_stats: u64 = (@as(u64, r.area) << 32) |
                (@as(u64, cx) << 24) |
                (@as(u64, cy) << 16) |
                (@as(u64, r.perimeter & 0xFFFF));
            std.mem.writeInt(u64, &count_buf, packed_stats, .little);
            hasher.update(&count_buf);
        }

        // Hash canonical label grid bytes
        const label_bytes = std.mem.sliceAsBytes(ws.labels[0..]);
        hasher.update(label_bytes);
    }

    return hasher.final();
}
