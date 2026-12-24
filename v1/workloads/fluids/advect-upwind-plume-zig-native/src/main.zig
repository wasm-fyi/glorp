const W: usize = 32;
const H: usize = 32;
const CELLS: usize = W * H;

var conc: [CELLS]i32 = undefined;
var next_conc: [CELLS]i32 = undefined;
var vel_u: [CELLS]i32 = undefined;
var vel_v: [CELLS]i32 = undefined;

export fn benchmark() u32 {
    // Initialize rotating vortex velocity field (fixed-point, scale 256) and plume source.
    for (0..H) |y| {
        for (0..W) |x| {
            const idx = y * W + x;
            const dx: i32 = @as(i32, @intCast(x)) - 16;
            const dy: i32 = @as(i32, @intCast(y)) - 16;
            vel_u[idx] = -dy * 4 + 24;
            vel_v[idx] = dx * 4 + 12;
            const sx: i32 = @as(i32, @intCast(x)) - 10;
            const sy: i32 = @as(i32, @intCast(y)) - 10;
            conc[idx] = if (sx * sx + sy * sy <= 16) 65536 else 0;
            next_conc[idx] = 0;
        }
    }

    // 40 first-order upwind advection steps.
    for (0..40) |_| {
        for (1..H - 1) |y| {
            const row = y * W;
            for (1..W - 1) |x| {
                const idx = row + x;
                const c = conc[idx];
                const u = vel_u[idx];
                const v = vel_v[idx];

                const dcdx = if (u >= 0) (c - conc[idx - 1]) else (conc[idx + 1] - c);
                const dcdy = if (v >= 0) (c - conc[idx - W]) else (conc[idx + W] - c);

                var cn = c - ((u * dcdx + v * dcdy) >> 10);
                if (cn < 0) cn = 0;
                next_conc[idx] = cn;
            }
        }
        // Continuous plume injection at (8, 8).
        next_conc[8 * W + 8] = 65536;
        @memcpy(conc[0..CELLS], next_conc[0..CELLS]);
    }

    var hash: u32 = 0x811c9dc5;
    for (0..CELLS) |i| {
        hash = (hash *% 16777619) ^ @as(u32, @bitCast(conc[i]));
    }
    return hash;
}
