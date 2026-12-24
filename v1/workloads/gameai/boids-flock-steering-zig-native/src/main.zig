const N: usize = 64;
const PERCEPT_R2: i32 = 400 * 400;
const SEP_R2: i32 = 120 * 120;

var px: [N]i32 = undefined;
var py: [N]i32 = undefined;
var vx: [N]i32 = undefined;
var vy: [N]i32 = undefined;
var nx: [N]i32 = undefined;
var ny: [N]i32 = undefined;

export fn benchmark() u32 {
    var rng: u32 = 0x10203040;
    for (0..N) |i| {
        rng = rng *% 1664525 +% 1013904223;
        px[i] = @intCast((rng >> 16) & 2047);
        rng = rng *% 1664525 +% 1013904223;
        py[i] = @intCast((rng >> 16) & 2047);
        vx[i] = @as(i32, @intCast((i * 7) % 33)) - 16;
        vy[i] = @as(i32, @intCast((i * 11) % 33)) - 16;
    }

    // 20 boids flock steering steps (separation, alignment, cohesion).
    for (0..20) |_| {
        for (0..N) |i| {
            var sep_x: i32 = 0;
            var sep_y: i32 = 0;
            var ali_x: i32 = 0;
            var ali_y: i32 = 0;
            var coh_x: i32 = 0;
            var coh_y: i32 = 0;
            var cnt: i32 = 0;

            for (0..N) |j| {
                if (i == j) continue;
                const dx = px[j] - px[i];
                const dy = py[j] - py[i];
                const d2 = dx * dx + dy * dy;
                if (d2 < PERCEPT_R2) {
                    cnt += 1;
                    ali_x += vx[j];
                    ali_y += vy[j];
                    coh_x += px[j];
                    coh_y += py[j];
                    if (d2 < SEP_R2) {
                        sep_x -= dx;
                        sep_y -= dy;
                    }
                }
            }

            var nvx = vx[i];
            var nvy = vy[i];
            if (cnt > 0) {
                const avg_vx = @divTrunc(ali_x, cnt);
                const avg_vy = @divTrunc(ali_y, cnt);
                const avg_px = @divTrunc(coh_x, cnt);
                const avg_py = @divTrunc(coh_y, cnt);

                nvx += (avg_vx - nvx) >> 3;
                nvy += (avg_vy - nvy) >> 3;
                nvx += (avg_px - px[i]) >> 6;
                nvy += (avg_py - py[i]) >> 6;
                nvx += sep_x >> 4;
                nvy += sep_y >> 4;
            }

            // Clamp velocity to [-40, 40] and wrap position in [0, 2047].
            if (nvx > 40) nvx = 40 else if (nvx < -40) nvx = -40;
            if (nvy > 40) nvy = 40 else if (nvy < -40) nvy = -40;
            vx[i] = nvx;
            vy[i] = nvy;
            nx[i] = (px[i] + nvx + 2048) & 2047;
            ny[i] = (py[i] + nvy + 2048) & 2047;
        }
        @memcpy(px[0..N], nx[0..N]);
        @memcpy(py[0..N], ny[0..N]);
    }

    var h: u32 = 0x811c9dc5;
    for (0..N) |i| {
        h = (h *% 16777619) ^ @as(u32, @bitCast(px[i] +% (py[i] << 11)));
    }
    return h;
}
