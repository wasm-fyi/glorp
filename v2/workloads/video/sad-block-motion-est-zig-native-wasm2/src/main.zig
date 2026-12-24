// Block motion estimation via minimum SAD in a +/-7 pixel search window.

const FRAME_W = 48;
const FRAME_H = 48;
const BLK = 8;

var g_ref: [FRAME_W * FRAME_H]u8 = undefined;
var g_cur: [FRAME_W * FRAME_H]u8 = undefined;

export fn benchmark() u32 {
    var seed: u32 = 0x5AD8_0007;
    for (0..FRAME_W * FRAME_H) |i| {
        seed = seed *% 1664525 +% 1013904223;
        g_ref[i] = @intCast((seed >> 24) & 0xFF);
    }

    // Build shifted current frame from reference with slight noise
    @memcpy(g_cur[0 .. FRAME_W * FRAME_H], g_ref[0 .. FRAME_W * FRAME_H]);
    for (8..FRAME_H - 8) |y| {
        for (8..FRAME_W - 8) |x| {
            const sx = x - 2;
            const sy = y + 3;
            g_cur[y * FRAME_W + x] = g_ref[sy * FRAME_W + sx] +% @as(u8, @intCast((x + y) & 3));
        }
    }

    var hash: u32 = 0x9E37_79B9;
    var by: usize = 8;
    while (by <= FRAME_H - 16) : (by += BLK) {
        var bx: usize = 8;
        while (bx <= FRAME_W - 16) : (bx += BLK) {
            var best_sad: u32 = 0xFFFF_FFFF;
            var best_dx: i32 = 0;
            var best_dy: i32 = 0;

            var dy: i32 = -7;
            while (dy <= 7) : (dy += 1) {
                var dx: i32 = -7;
                while (dx <= 7) : (dx += 1) {
                    var sad: u32 = 0;
                    const ry0: usize = @intCast(@as(i32, @intCast(by)) + dy);
                    const rx0: usize = @intCast(@as(i32, @intCast(bx)) + dx);
                    for (0..BLK) |r| {
                        const c_row = (by + r) * FRAME_W + bx;
                        const r_row = (ry0 + r) * FRAME_W + rx0;
                        for (0..BLK) |c| {
                            const a: i32 = g_cur[c_row + c];
                            const b: i32 = g_ref[r_row + c];
                            const d = a -% b;
                            sad +%= @bitCast(if (d < 0) -%d else d);
                        }
                    }
                    if (sad < best_sad) {
                        best_sad = sad;
                        best_dx = dx;
                        best_dy = dy;
                    }
                }
            }
            const mv: u32 = @bitCast((best_dx *% 16) +% best_dy);
            hash = (hash *% 31) ^ best_sad ^ mv;
        }
    }
    return hash;
}
