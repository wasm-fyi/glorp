const std = @import("std");
const types = @import("types.zig");
const Plane = types.Plane;
const TrellisWorkspace = types.TrellisWorkspace;
const Eedi3Params = types.Eedi3Params;
const MDIS = types.MDIS;
const TPITCH = types.TPITCH;
const NRAD = types.NRAD;
const PAD = types.PAD;

// Mirror-pad a single scanline into a padded scratch row so [x + d + k] never branches
pub fn padScanline(src_row: []const f32, dst_pad: []f32) void {
    const w = src_row.len;
    @memcpy(dst_pad[PAD .. PAD + w], src_row);

    // Left mirror reflection
    for (0..PAD) |i| {
        const dist = PAD - i;
        const idx = if (dist < w) dist else (w - 1);
        dst_pad[i] = src_row[idx];
    }

    // Right mirror reflection
    for (0..PAD) |i| {
        const idx = if (i + 1 < w) (w - 2 - i) else 0;
        dst_pad[PAD + w + i] = src_row[idx];
    }
}

// Computes the EEDI3 directional connection cost volume ccosts[x][d + MDIS]
// for an entire missing scanline using 4-lane SIMD vectorization.
pub fn calculateConnectionCosts(
    ws: *TrellisWorkspace,
    w: usize,
    params: Eedi3Params,
) void {
    const r0 = ws.pad_r0;
    const r1 = ws.pad_r1;
    const r2 = ws.pad_r2;
    const r3 = ws.pad_r3;

    const alpha = params.alpha;
    const beta = params.beta;
    const rest = 1.0 - alpha - beta;
    const inv_nrad_len: f32 = 1.0 / @as(f32, @floatFromInt(2 * NRAD + 1));
    const beta_scale: f32 = (beta * 255.0) / @as(f32, @floatFromInt(MDIS));

    const V4 = @Vector(4, f32);
    const v_alpha: V4 = @splat(alpha * inv_nrad_len);
    const v_rest: V4 = @splat(rest * 0.25);
    const v_three: V4 = @splat(3.0);
    const v_beta_scale: V4 = @splat(beta_scale);

    for (0..w) |x| {
        const cx = PAD + x;
        const row_costs = ws.ccosts[x * TPITCH .. (x + 1) * TPITCH];

        // Vectorize 4 disparities at a time across [-MDIS .. +MDIS] (41 entries: 10*4 + 1)
        var d_idx: usize = 0;
        while (d_idx + 4 <= TPITCH) : (d_idx += 4) {
            const d0: isize = @as(isize, @intCast(d_idx)) - @as(isize, MDIS);

            // Accumulate local 5-tap patch L1 difference: sum_{k=-2..+2} |r1[cx+d+k] - r2[cx-d+k]|
            var s0: V4 = @splat(0.0);
            inline for (0..(2 * NRAD + 1)) |ki| {
                const k: isize = @as(isize, @intCast(ki)) - @as(isize, NRAD);
                const base_p = @as(usize, @intCast(@as(isize, @intCast(cx)) + d0 + k));
                const base_m = @as(usize, @intCast(@as(isize, @intCast(cx)) - d0 + k));

                const a = V4{ r1[base_p], r1[base_p + 1], r1[base_p + 2], r1[base_p + 3] };
                const b = V4{ r2[base_m], r2[base_m - 1], r2[base_m - 2], r2[base_m - 3] };
                s0 += @abs(a - b);
            }

            // Outer scanline cubic curvature & 2nd-derivative consistency term
            const p1 = @as(usize, @intCast(@as(isize, @intCast(cx)) + d0));
            const m1 = @as(usize, @intCast(@as(isize, @intCast(cx)) - d0));

            const vr0 = V4{ r0[p1], r0[p1 + 1], r0[p1 + 2], r0[p1 + 3] };
            const vr1 = V4{ r1[p1], r1[p1 + 1], r1[p1 + 2], r1[p1 + 3] };
            const vr2 = V4{ r2[m1], r2[m1 - 1], r2[m1 - 2], r2[m1 - 3] };
            const vr3 = V4{ r3[m1], r3[m1 - 1], r3[m1 - 2], r3[m1 - 3] };

            // 3rd-order finite difference along candidate edge: |r0 - 3*r1 + 3*r2 - r3|
            const curv = @abs((vr0 - v_three * vr1) + (v_three * vr2 - vr3));

            // Disparity magnitude prior |d|
            const vd = V4{
                @floatFromInt(@abs(d0)),
                @floatFromInt(@abs(d0 + 1)),
                @floatFromInt(@abs(d0 + 2)),
                @floatFromInt(@abs(d0 + 3)),
            };

            const total = v_alpha * s0 + v_beta_scale * vd + v_rest * curv;
            row_costs[d_idx + 0] = total[0];
            row_costs[d_idx + 1] = total[1];
            row_costs[d_idx + 2] = total[2];
            row_costs[d_idx + 3] = total[3];
        }

        // Scalar tail for final disparity d = +MDIS (index 40)
        while (d_idx < TPITCH) : (d_idx += 1) {
            const d: isize = @as(isize, @intCast(d_idx)) - @as(isize, MDIS);
            var s0: f32 = 0.0;
            inline for (0..(2 * NRAD + 1)) |ki| {
                const k: isize = @as(isize, @intCast(ki)) - @as(isize, NRAD);
                const idx_p = @as(usize, @intCast(@as(isize, @intCast(cx)) + d + k));
                const idx_m = @as(usize, @intCast(@as(isize, @intCast(cx)) - d + k));
                s0 += @abs(r1[idx_p] - r2[idx_m]);
            }
            const p1 = @as(usize, @intCast(@as(isize, @intCast(cx)) + d));
            const m1 = @as(usize, @intCast(@as(isize, @intCast(cx)) - d));
            const curv = @abs((r0[p1] - 3.0 * r1[p1]) + (3.0 * r2[m1] - r3[m1]));
            const abs_d: f32 = @floatFromInt(@abs(d));
            row_costs[d_idx] = (alpha * inv_nrad_len) * s0 + beta_scale * abs_d + (rest * 0.25) * curv;
        }
    }
}
