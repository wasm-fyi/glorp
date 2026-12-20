const std = @import("std");

pub const NUM_WAYPOINTS: usize = 128;

pub const Waypoint = struct {
    x: f64 = 0.0,
    y: f64 = 0.0,
    kappa: f64 = 0.0,
    v_ref: f64 = 0.0,
};

pub const PursuitConfig = struct {
    ld_min: f64,
    ld_max: f64,
    kv_speed: f64,
    k_curv: f64,
    wheelbase: f64,
    track_width: f64,
    max_steer: f64,
    v_max: f64,
    curv_speed_gain: f64,
};

pub const PathRing = struct {
    pts: [NUM_WAYPOINTS]Waypoint = @splat(.{}),

    pub fn buildCircuit(self: *PathRing, v_max: f64, curv_gain: f64) void {
        // Smooth closed figure-8 / chicane circuit
        for (0..NUM_WAYPOINTS) |i| {
            const t = (2.0 * std.math.pi * @as(f64, @floatFromInt(i))) / @as(f64, @floatFromInt(NUM_WAYPOINTS));
            self.pts[i].x = 22.0 * std.math.sin(t) + 3.5 * std.math.sin(3.0 * t);
            self.pts[i].y = 14.0 * std.math.sin(2.0 * t) + 2.5 * std.math.cos(t);
        }
        // Compute Menger curvature and curvature-adaptive target speed at each waypoint
        for (0..NUM_WAYPOINTS) |i| {
            const prev = (i + NUM_WAYPOINTS - 1) % NUM_WAYPOINTS;
            const next = (i + 1) % NUM_WAYPOINTS;
            const ax = self.pts[prev].x;
            const ay = self.pts[prev].y;
            const bx = self.pts[i].x;
            const by = self.pts[i].y;
            const cx = self.pts[next].x;
            const cy = self.pts[next].y;

            const abx = bx - ax;
            const aby = by - ay;
            const bcx = cx - bx;
            const bcy = cy - by;
            const cax = ax - cx;
            const cay = ay - cy;

            const area2 = abx * bcy - aby * bcx;
            const la = std.math.hypot(abx, aby);
            const lb = std.math.hypot(bcx, bcy);
            const lc = std.math.hypot(cax, cay);
            const denom = la * lb * lc;
            const kappa = if (denom > 1e-9) (2.0 * area2) / denom else 0.0;
            self.pts[i].kappa = kappa;
            self.pts[i].v_ref = v_max / (1.0 + curv_gain * @abs(kappa));
        }
    }

    pub fn findNearest(self: *const PathRing, px: f64, py: f64, hint_idx: usize) struct { idx: usize, dist_sq: f64 } {
        var best_idx = hint_idx % NUM_WAYPOINTS;
        var best_d2: f64 = 1e30;
        // Search forward/backward local window first, full ring fallback if far
        var off: usize = 0;
        while (off < 24) : (off += 1) {
            const idx = (hint_idx + NUM_WAYPOINTS - 4 + off) % NUM_WAYPOINTS;
            const dx = self.pts[idx].x - px;
            const dy = self.pts[idx].y - py;
            const d2 = dx * dx + dy * dy;
            if (d2 < best_d2) {
                best_d2 = d2;
                best_idx = idx;
            }
        }
        if (best_d2 > 25.0) {
            for (0..NUM_WAYPOINTS) |idx| {
                const dx = self.pts[idx].x - px;
                const dy = self.pts[idx].y - py;
                const d2 = dx * dx + dy * dy;
                if (d2 < best_d2) {
                    best_d2 = d2;
                    best_idx = idx;
                }
            }
        }
        return .{ .idx = best_idx, .dist_sq = best_d2 };
    }
};

pub fn segmentCircleIntersect(
    ax: f64,
    ay: f64,
    bx: f64,
    by: f64,
    cx: f64,
    cy: f64,
    r: f64,
) ?struct { x: f64, y: f64, t: f64 } {
    const dx = bx - ax;
    const dy = by - ay;
    const fx = ax - cx;
    const fy = ay - cy;

    const a = dx * dx + dy * dy;
    if (a < 1e-12) return null;
    const b = 2.0 * (fx * dx + fy * dy);
    const c = (fx * fx + fy * fy) - r * r;
    const disc = b * b - 4.0 * a * c;
    if (disc < 0.0) return null;

    const sq = std.math.sqrt(disc);
    const inv2a = 0.5 / a;
    const t2 = (-b + sq) * inv2a;
    if (t2 >= 0.0 and t2 <= 1.0) {
        return .{ .x = ax + t2 * dx, .y = ay + t2 * dy, .t = t2 };
    }
    const t1 = (-b - sq) * inv2a;
    if (t1 >= 0.0 and t1 <= 1.0) {
        return .{ .x = ax + t1 * dx, .y = ay + t1 * dy, .t = t1 };
    }
    return null;
}

pub const PursuitOutput = struct {
    nearest_idx: usize,
    cte: f64,
    ld: f64,
    gamma: f64,
    steer_angle: f64,
    v_target: f64,
    v_left: f64,
    v_right: f64,
};

pub fn computePursuit(
    ring: *const PathRing,
    px: f64,
    py: f64,
    yaw: f64,
    v_cur: f64,
    hint_idx: usize,
    cfg: PursuitConfig,
) PursuitOutput {
    const near = ring.findNearest(px, py, hint_idx);
    const cte = std.math.sqrt(near.dist_sq);
    const local_kappa = ring.pts[near.idx].kappa;

    // Speed- and curvature-adaptive lookahead distance
    const raw_ld = cfg.kv_speed * @abs(v_cur) + cfg.ld_min - cfg.k_curv * @abs(local_kappa);
    const ld = std.math.clamp(raw_ld, cfg.ld_min, cfg.ld_max);

    var gx = ring.pts[(near.idx + 4) % NUM_WAYPOINTS].x;
    var gy = ring.pts[(near.idx + 4) % NUM_WAYPOINTS].y;
    var found = false;

    // Search forward along polyline segments for lookahead circle intersection
    var k: usize = 0;
    while (k < 28) : (k += 1) {
        const idx0 = (near.idx + k) % NUM_WAYPOINTS;
        const idx1 = (idx0 + 1) % NUM_WAYPOINTS;
        if (segmentCircleIntersect(
            ring.pts[idx0].x,
            ring.pts[idx0].y,
            ring.pts[idx1].x,
            ring.pts[idx1].y,
            px,
            py,
            ld,
        )) |hit| {
            gx = hit.x;
            gy = hit.y;
            found = true;
            break;
        }
    }
    if (!found) {
        const fb = (near.idx + 3) % NUM_WAYPOINTS;
        gx = ring.pts[fb].x;
        gy = ring.pts[fb].y;
    }

    // Transform goal point into robot body frame (+x forward, +y left)
    const dx = gx - px;
    const dy = gy - py;
    const cy = std.math.cos(yaw);
    const sy = std.math.sin(yaw);
    const ly = -sy * dx + cy * dy;
    const dist_sq = @max(dx * dx + dy * dy, 1e-6);

    const gamma = (2.0 * ly) / dist_sq;
    const steer = std.math.clamp(std.math.atan(cfg.wheelbase * gamma), -cfg.max_steer, cfg.max_steer);
    const v_target = ring.pts[near.idx].v_ref;

    const half_w = 0.5 * cfg.track_width;
    const v_left = v_target * (1.0 - half_w * gamma);
    const v_right = v_target * (1.0 + half_w * gamma);

    return .{
        .nearest_idx = near.idx,
        .cte = cte,
        .ld = ld,
        .gamma = gamma,
        .steer_angle = steer,
        .v_target = v_target,
        .v_left = v_left,
        .v_right = v_right,
    };
}
