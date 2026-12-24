const GRID: usize = 32;

var log_odds: [GRID * GRID]i16 = undefined;
var log_snap: [GRID * GRID]i16 = undefined;

fn clampOdds(v: i16) i16 {
    if (v < -120) return -120;
    if (v > 120) return 120;
    return v;
}

fn traceBeam(x0_in: i32, y0_in: i32, x1: i32, y1: i32) void {
    var x0 = x0_in;
    var y0 = y0_in;
    const dx: i32 = if (x1 >= x0) x1 - x0 else x0 - x1;
    const sx: i32 = if (x0 < x1) 1 else -1;
    const dy: i32 = -(if (y1 >= y0) y1 - y0 else y0 - y1);
    const sy: i32 = if (y0 < y1) 1 else -1;
    var err = dx +% dy;

    var steps: u32 = 0;
    while (steps < 64) : (steps += 1) {
        if (x0 >= 0 and x0 < GRID and y0 >= 0 and y0 < GRID) {
            const idx: usize = @as(usize, @intCast(y0)) * GRID + @as(usize, @intCast(x0));
            if (x0 == x1 and y0 == y1) {
                log_odds[idx] = clampOdds(log_odds[idx] +% 18); // occupied hit
                break;
            } else {
                log_odds[idx] = clampOdds(log_odds[idx] -% 6); // free traversal
            }
        }
        if (x0 == x1 and y0 == y1) break;
        const e2 = err *% 2;
        if (e2 >= dy) {
            err +%= dy;
            x0 +%= sx;
        }
        if (e2 <= dx) {
            err +%= dx;
            y0 +%= sy;
        }
    }
}

export fn benchmark() u32 {
    var i: usize = 0;
    while (i < GRID * GRID) : (i += 1) {
        log_odds[i] = 0;
    }

    // Trace 48 synthetic lidar scans from 4 robot poses
    const poses = [4][2]i32{
        .{ 16, 16 },
        .{ 12, 18 },
        .{ 20, 14 },
        .{ 15, 12 },
    };
    var seed: u32 = 0x6c696461;
    var p: usize = 0;
    while (p < 4) : (p += 1) {
        const rx = poses[p][0];
        const ry = poses[p][1];
        var b: u32 = 0;
        while (b < 32) : (b += 1) {
            seed = seed *% 1664525 +% 1013904223;
            const hx: i32 = @intCast((seed >> 24) & 31);
            const hy: i32 = @intCast((seed >> 16) & 31);
            traceBeam(rx, ry, hx, hy);
        }
    }

    @memcpy(&log_snap, &log_odds);

    var acc: u32 = 2166136261;
    var occ_cnt: u32 = 0;
    i = 0;
    while (i < GRID * GRID) : (i += 1) {
        const v = log_snap[i];
        if (v > 0) occ_cnt +%= 1;
        acc = (acc ^ @as(u32, @as(u16, @bitCast(v)))) *% 16777619;
    }
    return acc ^ (occ_cnt << 16);
}
