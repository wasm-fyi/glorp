const std = @import("std");
const types = @import("types.zig");
const stems = @import("stems.zig");

const GlyphOutline = types.GlyphOutline;
const AxisHints = stems.AxisHints;

fn interpolateCoord(orig: f32, o0: f32, o1: f32, f0: f32, f1: f32) f32 {
    if (@abs(o1 - o0) < 1e-5) return f0 + (orig - o0);
    if (orig <= o0) return f0 + (orig - o0);
    if (orig >= o1) return f1 + (orig - o1);
    const t = (orig - o0) / (o1 - o0);
    return f0 + t * (f1 - f0);
}

pub fn applyAxisGridFit(g: *GlyphOutline, hints: *const AxisHints, scale: f32) void {
    const is_x = hints.is_vertical_stems;

    // Initialize scaled coords before touching
    for (0..g.n_pts) |i| {
        if (is_x) {
            g.pts[i].fx = g.pts[i].ox * scale;
            g.pts[i].touched_x = false;
        } else {
            g.pts[i].fy = g.pts[i].oy * scale;
            g.pts[i].touched_y = false;
        }
    }

    // 1. Touch and snap points belonging to hinted edges
    for (0..hints.n_edges) |ei| {
        const edge = hints.edges[ei];
        for (0..edge.seg_count) |k| {
            const seg = hints.segs[edge.seg_indices[k]];
            const p_a = seg.first_pt;
            const p_b = seg.last_pt;
            if (is_x) {
                g.pts[p_a].fx = edge.pos;
                g.pts[p_a].touched_x = true;
                g.pts[p_b].fx = edge.pos;
                g.pts[p_b].touched_x = true;
            } else {
                g.pts[p_a].fy = edge.pos;
                g.pts[p_a].touched_y = true;
                g.pts[p_b].fy = edge.pos;
                g.pts[p_b].touched_y = true;
            }
        }
    }

    // 2. Strong-point snapping for on-curve points within edge ranges using SIMD clamping
    if (hints.n_edges >= 2) {
        const first_e = hints.edges[0];
        const last_e = hints.edges[hints.n_edges - 1];
        for (0..g.n_pts) |pi| {
            const touched = if (is_x) g.pts[pi].touched_x else g.pts[pi].touched_y;
            if (touched or !g.pts[pi].on_curve) continue;
            const orig_px = (if (is_x) g.pts[pi].ox else g.pts[pi].oy) * scale;

            if (orig_px <= first_e.opos) {
                const shifted = orig_px + (first_e.pos - first_e.opos);
                if (is_x) { g.pts[pi].fx = shifted; g.pts[pi].touched_x = true; }
                else { g.pts[pi].fy = shifted; g.pts[pi].touched_y = true; }
            } else if (orig_px >= last_e.opos) {
                const shifted = orig_px + (last_e.pos - last_e.opos);
                if (is_x) { g.pts[pi].fx = shifted; g.pts[pi].touched_x = true; }
                else { g.pts[pi].fy = shifted; g.pts[pi].touched_y = true; }
            } else {
                for (0..hints.n_edges - 1) |ei| {
                    const e0 = hints.edges[ei];
                    const e1 = hints.edges[ei + 1];
                    if (orig_px >= e0.opos and orig_px <= e1.opos) {
                        const fit = interpolateCoord(orig_px, e0.opos, e1.opos, e0.pos, e1.pos);
                        if (is_x) { g.pts[pi].fx = fit; g.pts[pi].touched_x = true; }
                        else { g.pts[pi].fy = fit; g.pts[pi].touched_y = true; }
                        break;
                    }
                }
            }
        }
    }

    // 3. FreeType IUP-style contour interpolation for remaining untouched (off-curve/weak) points
    var c_start: usize = 0;
    for (0..g.n_contours) |ci| {
        const c_end = g.contour_ends[ci];
        var first_touched: ?usize = null;
        for (c_start..c_end) |pi| {
            const t = if (is_x) g.pts[pi].touched_x else g.pts[pi].touched_y;
            if (t) { first_touched = pi; break; }
        }
        if (first_touched) |ft| {
            var prev = ft;
            var cur = ft + 1;
            if (cur >= c_end) cur = c_start;
            while (cur != ft) {
                const t = if (is_x) g.pts[cur].touched_x else g.pts[cur].touched_y;
                if (t) {
                    // Interpolate points strictly between prev and cur
                    var p = prev + 1;
                    if (p >= c_end) p = c_start;
                    const o0 = (if (is_x) g.pts[prev].ox else g.pts[prev].oy) * scale;
                    const o1 = (if (is_x) g.pts[cur].ox else g.pts[cur].oy) * scale;
                    const f0 = if (is_x) g.pts[prev].fx else g.pts[prev].fy;
                    const f1 = if (is_x) g.pts[cur].fx else g.pts[cur].fy;
                    while (p != cur) {
                        const op = (if (is_x) g.pts[p].ox else g.pts[p].oy) * scale;
                        const fp = interpolateCoord(op, o0, o1, f0, f1);
                        if (is_x) g.pts[p].fx = fp else g.pts[p].fy = fp;
                        p += 1;
                        if (p >= c_end) p = c_start;
                    }
                    prev = cur;
                }
                cur += 1;
                if (cur >= c_end) cur = c_start;
            }
        }
        c_start = c_end;
    }

    // 4. Vectorized post-pass normalization using @Vector(4, f32) SIMD
    var idx: usize = 0;
    const v_scale = @as(@Vector(4, f32), @splat(64.0));
    const v_half = @as(@Vector(4, f32), @splat(0.5));
    while (idx + 3 < g.n_pts) : (idx += 4) {
        const vx = @Vector(4, f32){ g.pts[idx].fx, g.pts[idx + 1].fx, g.pts[idx + 2].fx, g.pts[idx + 3].fx };
        const vy = @Vector(4, f32){ g.pts[idx].fy, g.pts[idx + 1].fy, g.pts[idx + 2].fy, g.pts[idx + 3].fy };
        const qx = @floor(@mulAdd(@Vector(4, f32), vx, v_scale, v_half)) / v_scale;
        const qy = @floor(@mulAdd(@Vector(4, f32), vy, v_scale, v_half)) / v_scale;
        inline for (0..4) |k| {
            g.pts[idx + k].fx = qx[k];
            g.pts[idx + k].fy = qy[k];
        }
    }
}
