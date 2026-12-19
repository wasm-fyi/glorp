const std = @import("std");
const types = @import("types.zig");
const cost = @import("cost.zig");
const viterbi = @import("viterbi.zig");

const Plane = types.Plane;
const TrellisWorkspace = types.TrellisWorkspace;
const Eedi3Params = types.Eedi3Params;
const PAD = types.PAD;

// EEDI3 vertical 2x field interpolator:
//   src_field: (W x H) known scanlines
//   dst_frame: (W x 2*H) full reconstructed progressive frame
//   field_offset: 0 if src_field holds even rows (0,2,4,...), 1 if odd rows (1,3,5,...)
// Returns accumulated disparity-path digest across all interpolated scanlines.
pub fn interpolateFieldEedi3(
    src_field: Plane,
    dst_frame: Plane,
    ws: *TrellisWorkspace,
    field_offset: usize,
    params: Eedi3Params,
) u64 {
    const w = src_field.w;
    const fh = src_field.h;
    var path_digest: u64 = 0x84222325cbf29ce4;

    // 1. Copy known field scanlines verbatim into dst_frame
    for (0..fh) |fy| {
        const dy = fy * 2 + field_offset;
        @memcpy(dst_frame.row(dy), src_field.rowConst(fy));
    }

    // 2. Interpolate every missing scanline using EEDI3 DP + cubic + vcheck
    for (0..fh) |fy| {
        // Missing scanline sits at dy = fy * 2 + (1 - field_offset)
        const dy = fy * 2 + (1 - field_offset);

        // Determine the 4 surrounding known field indices (clamped at frame borders):
        //   If field_offset == 0 (missing odd row 2*fy+1): neighbors are field rows fy-1, fy, fy+1, fy+2
        //   If field_offset == 1 (missing even row 2*fy):  neighbors are field rows fy-2, fy-1, fy, fy+1
        const base_above: isize = if (field_offset == 0) @intCast(fy) else @as(isize, @intCast(fy)) - 1;
        const max_f: isize = @intCast(fh - 1);

        const idx0: usize = @intCast(std.math.clamp(base_above - 1, 0, max_f));
        const idx1: usize = @intCast(std.math.clamp(base_above, 0, max_f));
        const idx2: usize = @intCast(std.math.clamp(base_above + 1, 0, max_f));
        const idx3: usize = @intCast(std.math.clamp(base_above + 2, 0, max_f));

        // Pad the 4 reference scanlines for branchless directional access
        cost.padScanline(src_field.rowConst(idx0), ws.pad_r0);
        cost.padScanline(src_field.rowConst(idx1), ws.pad_r1);
        cost.padScanline(src_field.rowConst(idx2), ws.pad_r2);
        cost.padScanline(src_field.rowConst(idx3), ws.pad_r3);

        // Build directional cost table & solve Viterbi DP trellis
        cost.calculateConnectionCosts(ws, w, params);
        const line_hash = viterbi.solveScanlineViterbi(ws, w, params);
        path_digest = (path_digest ^ line_hash) *% 0x100000001b3;

        // Reconstruct missing scanline pixels along optimal edge direction fpath[x]
        // with EEDI3 vcheck cubic reliability safeguard
        const out_row = dst_frame.row(dy);
        const r0 = ws.pad_r0;
        const r1 = ws.pad_r1;
        const r2 = ws.pad_r2;
        const r3 = ws.pad_r3;

        for (0..w) |x| {
            const cx: isize = @intCast(PAD + x);
            const d: isize = @intCast(ws.fpath[x]);

            // Edge-directed pair at (x + d) above and (x - d) below
            const p_above = r1[@intCast(cx + d)];
            const p_below = r2[@intCast(cx - d)];
            const p_outer0 = r0[@intCast(cx + 3 * d)];
            const p_outer3 = r3[@intCast(cx - 3 * d)];

            // 4-tap Catmull-Rom / EEDI3 directional cubic interpolation
            const eedi_lin = 0.5 * (p_above + p_below);
            const eedi_cub = (9.0 * (p_above + p_below) - (p_outer0 + p_outer3)) * 0.0625;
            const lo = @min(p_above, p_below);
            const hi = @max(p_above, p_below);
            // Clamp directional cubic overshoot to [lo, hi] for clean artifact-free edges
            const eedi_val = std.math.clamp(eedi_cub, lo, hi);

            // Vertical cubic reference for EEDI3 vcheck reliability test
            const v_above = r1[@intCast(cx)];
            const v_below = r2[@intCast(cx)];
            const v_outer0 = r0[@intCast(cx)];
            const v_outer3 = r3[@intCast(cx)];
            const v_cubic = types.clampPixel((9.0 * (v_above + v_below) - (v_outer0 + v_outer3)) * 0.0625);

            // EEDI3 vcheck: verify directional match consistency vs local neighborhood
            const d_pair_err = @abs(p_above - p_below);
            const v_dev = @abs(eedi_val - v_cubic);
            const max_v_ref = @max(@abs(v_above - v_cubic), @abs(v_below - v_cubic)) + params.vthresh2;

            var final_px = eedi_val;
            if (d_pair_err > params.vthresh0 and v_dev > max_v_ref) {
                // Smoothly blend toward vertical cubic fallback on unreliable/occluded textures
                const excess = (d_pair_err - params.vthresh0) / (params.vthresh1 - params.vthresh0);
                const blend = std.math.clamp(excess, 0.0, 1.0);
                final_px = eedi_val * (1.0 - blend) + v_cubic * blend;
            } else {
                // Blend 75% clamped directional cubic + 25% directional linear for anti-ringing
                final_px = 0.75 * eedi_val + 0.25 * eedi_lin;
            }

            out_row[x] = types.clampPixel(final_px);
        }
    }

    return path_digest;
}

// Matrix transpose helper for eedi3_rpow2 (vertical -> horizontal edge-directed upscaling)
pub fn transposePlane(src: Plane, dst: Plane) void {
    for (0..src.h) |y| {
        const srow = src.rowConst(y);
        for (0..src.w) |x| {
            dst.set(y, x, srow[x]);
        }
    }
}

// Full 2x2 EEDI3 upscaler (eedi3_rpow2):
//   src (W x H) -> vertical 2x (W x 2H) -> transpose (2H x W) -> vertical 2x (2H x 2W) -> transpose (2W x 2H)
pub fn upscale2x2Eedi3(
    src: Plane,
    dst: Plane,
    tmp_v: Plane, // W x 2H
    tmp_t1: Plane, // 2H x W
    tmp_t2: Plane, // 2H x 2W
    ws: *TrellisWorkspace,
    params: Eedi3Params,
) u64 {
    const h1 = interpolateFieldEedi3(src, tmp_v, ws, 0, params);
    transposePlane(tmp_v, tmp_t1);
    const h2 = interpolateFieldEedi3(tmp_t1, tmp_t2, ws, 0, params);
    transposePlane(tmp_t2, dst);
    return (h1 *% 0x9E3779B97F4A7C15) ^ h2;
}

// Baseline naive vertical linear interpolation (for quality gain verification!)
pub fn interpolateFieldLinearBaseline(src_field: Plane, dst_frame: Plane, field_offset: usize) void {
    const w = src_field.w;
    const fh = src_field.h;
    for (0..fh) |fy| {
        @memcpy(dst_frame.row(fy * 2 + field_offset), src_field.rowConst(fy));
    }
    for (0..fh) |fy| {
        const dy = fy * 2 + (1 - field_offset);
        const base_above: isize = if (field_offset == 0) @intCast(fy) else @as(isize, @intCast(fy)) - 1;
        const max_f: isize = @intCast(fh - 1);
        const idx1: usize = @intCast(std.math.clamp(base_above, 0, max_f));
        const idx2: usize = @intCast(std.math.clamp(base_above + 1, 0, max_f));
        const r1 = src_field.rowConst(idx1);
        const r2 = src_field.rowConst(idx2);
        const out = dst_frame.row(dy);
        for (0..w) |x| {
            out[x] = 0.5 * (r1[x] + r2[x]);
        }
    }
}
