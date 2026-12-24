// 8x8 intra-prediction (DC, Horizontal, Vertical, Planar) residual SAD evaluation.

fn absDiff(a: i32, b: i32) u32 {
    const d = a -% b;
    return @bitCast(if (d < 0) -%d else d);
}

export fn benchmark() u32 {
    var src_blk: [64]u8 = undefined;
    var blk: [64]u8 = undefined;
    var top: [8]u8 = undefined;
    var left: [8]u8 = undefined;

    var seed: u32 = 0x1A74_A808;
    var hash: u32 = 0x811C_9DC5;

    for (0..64) |_| {
        for (0..8) |i| {
            seed = seed *% 1664525 +% 1013904223;
            top[i] = @intCast((seed >> 24) & 0xFF);
            seed = seed *% 1664525 +% 1013904223;
            left[i] = @intCast((seed >> 24) & 0xFF);
        }
        for (0..64) |i| {
            seed = seed *% 1664525 +% 1013904223;
            const r = i / 8;
            const c = i % 8;
            const base = (@as(u32, top[c]) +% @as(u32, left[r])) >> 1;
            const jitter = (seed >> 24) & 15;
            src_blk[i] = @intCast((base +% jitter) & 0xFF);
        }

        @memcpy(blk[0..64], src_blk[0..64]);

        var dc_sum: u32 = 8;
        for (0..8) |i| dc_sum +%= @as(u32, top[i]) +% @as(u32, left[i]);
        const dc: i32 = @intCast(dc_sum >> 4);
        const top_right: i32 = top[7];
        const bottom_left: i32 = left[7];

        var sad_dc: u32 = 0;
        var sad_h: u32 = 0;
        var sad_v: u32 = 0;
        var sad_p: u32 = 0;

        for (0..8) |r| {
            const ri: i32 = @intCast(r);
            for (0..8) |c| {
                const ci: i32 = @intCast(c);
                const pix: i32 = blk[r * 8 + c];
                const pred_h: i32 = left[r];
                const pred_v: i32 = top[c];
                const horiz = (7 -% ci) *% @as(i32, left[r]) +% (ci +% 1) *% top_right;
                const vert = (7 -% ri) *% @as(i32, top[c]) +% (ri +% 1) *% bottom_left;
                const pred_p = (horiz +% vert +% 8) >> 4;

                sad_dc +%= absDiff(pix, dc);
                sad_h +%= absDiff(pix, pred_h);
                sad_v +%= absDiff(pix, pred_v);
                sad_p +%= absDiff(pix, pred_p);
            }
        }

        var best_mode: u32 = 0;
        var best_sad: u32 = sad_dc;
        if (sad_h < best_sad) {
            best_sad = sad_h;
            best_mode = 1;
        }
        if (sad_v < best_sad) {
            best_sad = sad_v;
            best_mode = 2;
        }
        if (sad_p < best_sad) {
            best_sad = sad_p;
            best_mode = 3;
        }
        hash = (hash *% 31) ^ best_sad ^ (best_mode << 24);
    }
    return hash;
}
