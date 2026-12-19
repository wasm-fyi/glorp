const std = @import("std");

pub const EROSION_RADIUS: usize = 3;
pub const BRUSH_LEN: usize = 37; // max cells inside radius 3 circle

pub const Brush = struct {
    dx: [BRUSH_LEN]i32,
    dy: [BRUSH_LEN]i32,
    weights: [BRUSH_LEN]f32,
    count: usize,

    pub fn init() Brush {
        var b: Brush = undefined;
        b.count = 0;
        var sum: f32 = 0.0;
        const r: i32 = @intCast(EROSION_RADIUS);
        var dy: i32 = -r;
        while (dy <= r) : (dy += 1) {
            var dx: i32 = -r;
            while (dx <= r) : (dx += 1) {
                const d2: f32 = @floatFromInt(dx * dx + dy * dy);
                const rf: f32 = @floatFromInt(EROSION_RADIUS);
                if (d2 < rf * rf) {
                    const w = 1.0 - @sqrt(d2) / rf;
                    b.dx[b.count] = dx;
                    b.dy[b.count] = dy;
                    b.weights[b.count] = w;
                    sum += w;
                    b.count += 1;
                }
            }
        }
        const inv_sum = 1.0 / sum;
        for (0..b.count) |i| {
            b.weights[i] *= inv_sum;
        }
        return b;
    }
};

const HeightGrad = struct {
    h: f32,
    gx: f32,
    gy: f32,
};

inline fn sampleHeightAndGrad(map: []const f32, w: usize, px: f32, py: f32) HeightGrad {
    const ix: usize = @intFromFloat(px);
    const iy: usize = @intFromFloat(py);
    const u = px - @as(f32, @floatFromInt(ix));
    const v = py - @as(f32, @floatFromInt(iy));

    const idx = iy * w + ix;
    const h00 = map[idx];
    const h10 = map[idx + 1];
    const h01 = map[idx + w];
    const h11 = map[idx + w + 1];

    const gx = (h10 - h00) * (1.0 - v) + (h11 - h01) * v;
    const gy = (h01 - h00) * (1.0 - u) + (h11 - h10) * u;
    const h = h00 * (1.0 - u) * (1.0 - v) + h10 * u * (1.0 - v) + h01 * (1.0 - u) * v + h11 * u * v;
    return .{ .h = h, .gx = gx, .gy = gy };
}

/// Runs Lagrangian droplet hydraulic erosion with sediment transport and river flux tracking.
pub fn erodeHydraulic(
    map: []f32,
    flux: []f32,
    w: usize,
    h: usize,
    num_droplets: usize,
    seed: u64,
) void {
    const brush = Brush.init();
    var rng = seed;

    const inertia: f32 = 0.14;
    const sediment_cap_factor: f32 = 3.8;
    const min_sediment_cap: f32 = 0.015;
    const erode_speed: f32 = 0.28;
    const deposit_speed: f32 = 0.30;
    const evaporate_speed: f32 = 0.025;
    const gravity: f32 = 4.0;
    const max_steps: usize = 48;

    const wf: f32 = @floatFromInt(w - 6);
    const hf: f32 = @floatFromInt(h - 6);

    for (0..num_droplets) |_| {
        rng +%= 0x9e3779b97f4a7c15;
        var z = rng;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        const r1: f32 = @as(f32, @floatFromInt(@as(u32, @truncate(z >> 40)))) * (1.0 / 16777216.0);
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        const r2: f32 = @as(f32, @floatFromInt(@as(u32, @truncate(z >> 40)))) * (1.0 / 16777216.0);

        var px: f32 = 3.0 + r1 * wf;
        var py: f32 = 3.0 + r2 * hf;
        var dx: f32 = 0.0;
        var dy: f32 = 0.0;
        var speed: f32 = 1.0;
        var water: f32 = 1.0;
        var sediment: f32 = 0.0;

        for (0..max_steps) |_| {
            const node_x: i32 = @intFromFloat(px);
            const node_y: i32 = @intFromFloat(py);
            const u = px - @as(f32, @floatFromInt(node_x));
            const v = py - @as(f32, @floatFromInt(node_y));
            const cell_idx: usize = @intCast(@as(usize, @intCast(node_y)) * w + @as(usize, @intCast(node_x)));

            const hg = sampleHeightAndGrad(map, w, px, py);

            // Accumulate droplet water into river-flow flux map
            flux[cell_idx] += water * 0.08;

            // Update direction with inertia and negative height gradient
            dx = dx * inertia - hg.gx * (1.0 - inertia);
            dy = dy * inertia - hg.gy * (1.0 - inertia);
            const len = @sqrt(dx * dx + dy * dy);
            if (len < 1e-5) {
                // Deterministic pseudo-random nudge on flat basin
                const ang: f32 = @as(f32, @floatFromInt((cell_idx * 2654435761) & 255)) * (6.2831853 / 256.0);
                dx = @cos(ang);
                dy = @sin(ang);
            } else {
                const inv_len = 1.0 / len;
                dx *= inv_len;
                dy *= inv_len;
            }

            const new_px = px + dx;
            const new_py = py + dy;
            if (new_px < 3.0 or new_px >= @as(f32, @floatFromInt(w - 4)) or new_py < 3.0 or new_py >= @as(f32, @floatFromInt(h - 4))) {
                break;
            }

            const new_hg = sampleHeightAndGrad(map, w, new_px, new_py);
            const delta_h = new_hg.h - hg.h;
            const cap = @max(-delta_h, min_sediment_cap) * speed * water * sediment_cap_factor;

            if (sediment > cap or delta_h > 0.0) {
                const deposit = if (delta_h > 0.0) @min(delta_h, sediment) else (sediment - cap) * deposit_speed;
                sediment -= deposit;
                map[cell_idx] += deposit * (1.0 - u) * (1.0 - v);
                map[cell_idx + 1] += deposit * u * (1.0 - v);
                map[cell_idx + w] += deposit * (1.0 - u) * v;
                map[cell_idx + w + 1] += deposit * u * v;
            } else {
                const erode_amt = @min((cap - sediment) * erode_speed, -delta_h);
                for (0..brush.count) |b_i| {
                    const bx: usize = @intCast(node_x + brush.dx[b_i]);
                    const by: usize = @intCast(node_y + brush.dy[b_i]);
                    const b_idx = by * w + bx;
                    const delta_e = @min(map[b_idx], erode_amt * brush.weights[b_i]);
                    map[b_idx] -= delta_e;
                    sediment += delta_e;
                }
            }

            speed = @sqrt(@max(0.05, speed * speed + (-delta_h) * gravity));
            water *= (1.0 - evaporate_speed);
            px = new_px;
            py = new_py;
        }
    }
}

/// Applies thermal talus relaxation so steep canyon walls settle smoothly.
pub fn thermalWeathering(map: []f32, scratch: []f32, w: usize, h: usize, iters: usize) void {
    const talus: f32 = 1.65;
    const rate: f32 = 0.24;

    for (0..iters) |_| {
        @memcpy(scratch, map);
        for (1..h - 1) |y| {
            const row = y * w;
            for (1..w - 1) |x| {
                const idx = row + x;
                const hc = scratch[idx];
                const nbs = [4]usize{ idx - 1, idx + 1, idx - w, idx + w };
                var max_diff: f32 = 0.0;
                var total_excess: f32 = 0.0;
                var diffs: [4]f32 = undefined;
                inline for (0..4) |k| {
                    const d = hc - scratch[nbs[k]];
                    if (d > talus) {
                        diffs[k] = d - talus;
                        total_excess += diffs[k];
                        if (d > max_diff) max_diff = d;
                    } else {
                        diffs[k] = 0.0;
                    }
                }
                if (total_excess > 0.0) {
                    const move = rate * (max_diff - talus);
                    map[idx] -= move;
                    const inv_tot = move / total_excess;
                    inline for (0..4) |k| {
                        if (diffs[k] > 0.0) {
                            map[nbs[k]] += diffs[k] * inv_tot;
                        }
                    }
                }
            }
        }
    }
}
