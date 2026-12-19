const std = @import("std");

pub const Point2D = struct {
    x: f32,
    y: f32,
    gx: f32,
    gy: f32,
};

pub const ArcSegment = struct {
    start: u32,
    len: u32,
    cx: f32,
    cy: f32,
    dir_x: f32,
    dir_y: f32,
    turn_sign: i8,
};

pub const ArcExtractionResult = struct {
    points: []Point2D,
    arcs: []ArcSegment,
};

const Vec4 = @Vector(4, f32);

pub fn extractDirectionalArcs(
    alloc: std.mem.Allocator,
    img: []const f32,
    width: usize,
    height: usize,
) !ArcExtractionResult {
    const n_pix = width * height;
    const gx = try alloc.alloc(f32, n_pix);
    const gy = try alloc.alloc(f32, n_pix);
    const mag = try alloc.alloc(f32, n_pix);
    const is_edge = try alloc.alloc(u8, n_pix);
    @memset(gx, 0.0);
    @memset(gy, 0.0);
    @memset(mag, 0.0);
    @memset(is_edge, 0);

    // 1. SIMD Sobel 3x3 gradient computation
    const two: Vec4 = @splat(2.0);
    for (1..height - 1) |y| {
        const row_m = (y - 1) * width;
        const row_0 = y * width;
        const row_p = (y + 1) * width;
        var x: usize = 1;
        while (x + 4 <= width - 1) : (x += 4) {
            const tl: Vec4 = img[row_m + x - 1 ..][0..4].*;
            const tc: Vec4 = img[row_m + x ..][0..4].*;
            const tr: Vec4 = img[row_m + x + 1 ..][0..4].*;
            const ml: Vec4 = img[row_0 + x - 1 ..][0..4].*;
            const mr: Vec4 = img[row_0 + x + 1 ..][0..4].*;
            const bl: Vec4 = img[row_p + x - 1 ..][0..4].*;
            const bc: Vec4 = img[row_p + x ..][0..4].*;
            const br: Vec4 = img[row_p + x + 1 ..][0..4].*;

            const sx = (tr - tl) + two * (mr - ml) + (br - bl);
            const sy = (bl - tl) + two * (bc - tc) + (br - tr);
            const m2 = @mulAdd(Vec4, sx, sx, sy * sy);
            const m = @sqrt(m2);

            gx[row_0 + x ..][0..4].* = sx;
            gy[row_0 + x ..][0..4].* = sy;
            mag[row_0 + x ..][0..4].* = m;
        }
        while (x < width - 1) : (x += 1) {
            const sx = (img[row_m + x + 1] - img[row_m + x - 1]) +
                2.0 * (img[row_0 + x + 1] - img[row_0 + x - 1]) +
                (img[row_p + x + 1] - img[row_p + x - 1]);
            const sy = (img[row_p + x - 1] - img[row_m + x - 1]) +
                2.0 * (img[row_p + x] - img[row_m + x]) +
                (img[row_p + x + 1] - img[row_m + x + 1]);
            gx[row_0 + x] = sx;
            gy[row_0 + x] = sy;
            mag[row_0 + x] = @sqrt(@mulAdd(f32, sx, sx, sy * sy));
        }
    }

    // 2. Non-maximum suppression along gradient normal
    const thresh: f32 = 38.0;
    for (2..height - 2) |y| {
        for (2..width - 2) |x| {
            const idx = y * width + x;
            const m = mag[idx];
            if (m < thresh) continue;

            const vx = gx[idx];
            const vy = gy[idx];
            const ax = @abs(vx);
            const ay = @abs(vy);

            var m1: f32 = 0.0;
            var m2: f32 = 0.0;
            if (ax > ay * 2.414) {
                m1 = mag[idx - 1];
                m2 = mag[idx + 1];
            } else if (ay > ax * 2.414) {
                m1 = mag[idx - width];
                m2 = mag[idx + width];
            } else if (vx * vy > 0.0) {
                m1 = mag[idx - width - 1];
                m2 = mag[idx + width + 1];
            } else {
                m1 = mag[idx - width + 1];
                m2 = mag[idx + width - 1];
            }

            if (m >= m1 and m >= m2) {
                is_edge[idx] = 1;
            }
        }
    }

    // 3. Curvature-linked directional arc-support grouping
    const visited = try alloc.alloc(u8, n_pix);
    @memset(visited, 0);

    var pts_buf = try alloc.alloc(Point2D, n_pix);
    var arcs_buf = try alloc.alloc(ArcSegment, 512);
    var n_pts: usize = 0;
    var n_arcs: usize = 0;

    const dx8 = [_]isize{ 1, 1, 0, -1, -1, -1, 0, 1 };
    const dy8 = [_]isize{ 0, 1, 1, 1, 0, -1, -1, -1 };

    const cos_max_turn: f32 = 0.78; // ~38 deg local tangent continuity

    for (2..height - 2) |sy| {
        for (2..width - 2) |sx| {
            const start_idx = sy * width + sx;
            if (is_edge[start_idx] == 0 or visited[start_idx] != 0) continue;

            const arc_start = n_pts;
            var cx: usize = sx;
            var cy: usize = sy;
            var prev_tx: f32 = -gy[start_idx] / (mag[start_idx] + 1e-6);
            var prev_ty: f32 = gx[start_idx] / (mag[start_idx] + 1e-6);
            var turn_sum: f32 = 0.0;
            var sum_x: f32 = 0.0;
            var sum_y: f32 = 0.0;

            while (true) {
                const cidx = cy * width + cx;
                visited[cidx] = 1;

                const inv_m = 1.0 / (mag[cidx] + 1e-6);
                const px_f: f32 = @floatFromInt(cx);
                const py_f: f32 = @floatFromInt(cy);
                pts_buf[n_pts] = .{
                    .x = px_f,
                    .y = py_f,
                    .gx = gx[cidx] * inv_m,
                    .gy = gy[cidx] * inv_m,
                };
                n_pts += 1;
                sum_x += px_f;
                sum_y += py_f;

                var best_nx: usize = 0;
                var best_ny: usize = 0;
                var best_score: f32 = -1.0;

                for (0..8) |k| {
                    const nx_s = @as(isize, @intCast(cx)) + dx8[k];
                    const ny_s = @as(isize, @intCast(cy)) + dy8[k];
                    if (nx_s < 1 or ny_s < 1 or nx_s >= @as(isize, @intCast(width - 1)) or ny_s >= @as(isize, @intCast(height - 1))) continue;
                    const nx: usize = @intCast(nx_s);
                    const ny: usize = @intCast(ny_s);
                    const nidx = ny * width + nx;
                    if (is_edge[nidx] == 0 or visited[nidx] != 0) continue;

                    const ninv = 1.0 / (mag[nidx] + 1e-6);
                    var ntx = -gy[nidx] * ninv;
                    var nty = gx[nidx] * ninv;
                    var dot = prev_tx * ntx + prev_ty * nty;
                    if (dot < 0.0) {
                        ntx = -ntx;
                        nty = -nty;
                        dot = -dot;
                    }
                    if (dot < cos_max_turn) continue;

                    // Check alignment with step vector
                    const step_x: f32 = @floatFromInt(dx8[k]);
                    const step_y: f32 = @floatFromInt(dy8[k]);
                    const step_norm = @sqrt(step_x * step_x + step_y * step_y);
                    const align_s = @abs((step_x * prev_tx + step_y * prev_ty) / step_norm);
                    const score = dot * 0.65 + align_s * 0.35;
                    if (score > best_score) {
                        best_score = score;
                        best_nx = nx;
                        best_ny = ny;
                    }
                }

                if (best_score < 0.0) break;

                const bidx = best_ny * width + best_nx;
                const binv = 1.0 / (mag[bidx] + 1e-6);
                var ntx = -gy[bidx] * binv;
                var nty = gx[bidx] * binv;
                if (prev_tx * ntx + prev_ty * nty < 0.0) {
                    ntx = -ntx;
                    nty = -nty;
                }
                const cross = prev_tx * nty - prev_ty * ntx;
                // Break arc at sharp inflection if already sufficiently long
                if (n_pts - arc_start >= 10 and turn_sum * cross < -0.04) {
                    break;
                }
                turn_sum += cross;
                prev_tx = ntx;
                prev_ty = nty;
                cx = best_nx;
                cy = best_ny;
            }

            const arc_len = n_pts - arc_start;
            if (arc_len >= 12 and n_arcs < arcs_buf.len) {
                const inv_l: f32 = 1.0 / @as(f32, @floatFromInt(arc_len));
                const p0 = pts_buf[arc_start];
                const p1 = pts_buf[n_pts - 1];
                const cdx = p1.x - p0.x;
                const cdy = p1.y - p0.y;
                const cnorm = @sqrt(cdx * cdx + cdy * cdy) + 1e-6;
                arcs_buf[n_arcs] = .{
                    .start = @intCast(arc_start),
                    .len = @intCast(arc_len),
                    .cx = sum_x * inv_l,
                    .cy = sum_y * inv_l,
                    .dir_x = cdx / cnorm,
                    .dir_y = cdy / cnorm,
                    .turn_sign = if (turn_sum >= 0.0) 1 else -1,
                };
                n_arcs += 1;
            } else {
                n_pts = arc_start;
            }
        }
    }

    return .{
        .points = pts_buf[0..n_pts],
        .arcs = arcs_buf[0..n_arcs],
    };
}
