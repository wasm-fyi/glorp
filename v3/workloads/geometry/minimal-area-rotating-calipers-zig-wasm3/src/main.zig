const std = @import("std");
const math = std.math;

const Vec2 = struct {
    x: f64,
    y: f64,

    inline fn sub(a: Vec2, b: Vec2) Vec2 {
        return .{ .x = a.x - b.x, .y = a.y - b.y };
    }

    inline fn dot(a: Vec2, b: Vec2) f64 {
        return a.x * b.x + a.y * b.y;
    }

    inline fn cross(a: Vec2, b: Vec2) f64 {
        return a.x * b.y - a.y * b.x;
    }
};

const ObbResult = struct {
    area: f64,
    perimeter: f64,
    center: Vec2,
    axis_u: Vec2,
    axis_v: Vec2,
    width: f64,
    height: f64,
};

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn randUnit(state: *u64) f64 {
    const u = splitmix64(state) >> 11;
    return @as(f64, @floatFromInt(u)) * (1.0 / 9007199254740992.0);
}

fn orient2d(a: Vec2, b: Vec2, c: Vec2) f64 {
    return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
}

fn lessThanVec2(_: void, a: Vec2, b: Vec2) bool {
    if (a.x != b.x) return a.x < b.x;
    return a.y < b.y;
}

/// Andrew's monotone chain returning strictly convex CCW polygon vertices.
fn convexHullCcw(allocator: std.mem.Allocator, pts_in: []const Vec2) ![]Vec2 {
    const n = pts_in.len;
    const pts = try allocator.alloc(Vec2, n);
    @memcpy(pts, pts_in);
    std.sort.pdq(Vec2, pts, {}, lessThanVec2);

    var hull = try allocator.alloc(Vec2, n * 2);
    var k: usize = 0;

    // Lower hull
    for (pts) |p| {
        while (k >= 2 and orient2d(hull[k - 2], hull[k - 1], p) <= 1e-12) {
            k -= 1;
        }
        hull[k] = p;
        k += 1;
    }

    // Upper hull
    const t = k + 1;
    var i: usize = n;
    while (i > 0) {
        i -= 1;
        const p = pts[i];
        while (k >= t and orient2d(hull[k - 2], hull[k - 1], p) <= 1e-12) {
            k -= 1;
        }
        hull[k] = p;
        k += 1;
    }

    if (k > 1) k -= 1;
    return hull[0..k];
}

/// Toussaint's O(n) rotating calipers minimum-area (and minimum-perimeter) enclosing rectangle.
fn rotatingCalipersMinArea(allocator: std.mem.Allocator, hull: []const Vec2) !struct { min_area: ObbResult, min_perim: ObbResult } {
    const n = hull.len;
    if (n < 3) {
        const empty = ObbResult{
            .area = 0,
            .perimeter = 0,
            .center = .{ .x = 0, .y = 0 },
            .axis_u = .{ .x = 1, .y = 0 },
            .axis_v = .{ .x = 0, .y = 1 },
            .width = 0,
            .height = 0,
        };
        return .{ .min_area = empty, .min_perim = empty };
    }

    // Precompute unit edge tangents and outward orthogonal edge normals
    var edge_u = try allocator.alloc(Vec2, n);
    var edge_n = try allocator.alloc(Vec2, n);
    for (0..n) |i| {
        const j = (i + 1) % n;
        const d = Vec2.sub(hull[j], hull[i]);
        const len = @sqrt(d.x * d.x + d.y * d.y);
        const inv = if (len > 1e-15) 1.0 / len else 0.0;
        edge_u[i] = .{ .x = d.x * inv, .y = d.y * inv };
        edge_n[i] = .{ .x = -edge_u[i].y, .y = edge_u[i].x }; // Leftward inward normal for CCW hull
    }

    // Initialize antipodal caliper pointers for edge 0
    var p_right: usize = 1;
    var p_top: usize = 1;
    var p_left: usize = 0;

    // Find initial extreme vertices along edge 0 tangent & normal
    {
        const axis_u0 = edge_u[0];
        const axis_v0 = edge_n[0];
        var max_u = Vec2.dot(hull[p_right], axis_u0);
        var max_v = Vec2.dot(hull[p_top], axis_v0);
        var min_u = Vec2.dot(hull[p_left], axis_u0);
        for (1..n) |idx| {
            const pu = Vec2.dot(hull[idx], axis_u0);
            const pv = Vec2.dot(hull[idx], axis_v0);
            if (pu >= max_u) {
                max_u = pu;
                p_right = idx;
            }
            if (pv >= max_v) {
                max_v = pv;
                p_top = idx;
            }
            if (pu <= min_u) {
                min_u = pu;
                p_left = idx;
            }
        }
    }

    var best_area = ObbResult{
        .area = math.inf(f64),
        .perimeter = math.inf(f64),
        .center = .{ .x = 0, .y = 0 },
        .axis_u = .{ .x = 1, .y = 0 },
        .axis_v = .{ .x = 0, .y = 1 },
        .width = 0,
        .height = 0,
    };
    var best_perim = best_area;

    // Step through each hull edge using monotonic antipodal pointers
    for (0..n) |i| {
        const u = edge_u[i];
        const v = edge_n[i];

        while (Vec2.dot(hull[(p_right + 1) % n], u) >= Vec2.dot(hull[p_right], u) - 1e-13) {
            const next_r = (p_right + 1) % n;
            if (Vec2.dot(hull[next_r], u) > Vec2.dot(hull[p_right], u)) {
                p_right = next_r;
            } else break;
        }
        // Keep p_top at or ahead of p_right
        if ((p_top + n - p_right) % n == 0 and Vec2.dot(hull[(p_top + 1) % n], v) > Vec2.dot(hull[p_top], v)) {
            p_top = (p_top + 1) % n;
        }
        while (true) {
            const next_t = (p_top + 1) % n;
            if (Vec2.dot(hull[next_t], v) > Vec2.dot(hull[p_top], v) + 1e-13) {
                p_top = next_t;
            } else break;
        }
        // Keep p_left advancing monotonically
        while (true) {
            const next_l = (p_left + 1) % n;
            if (Vec2.dot(hull[next_l], u) < Vec2.dot(hull[p_left], u) - 1e-13) {
                p_left = next_l;
            } else break;
        }

        const min_u = Vec2.dot(hull[p_left], u);
        const max_u = Vec2.dot(hull[p_right], u);
        const min_v = Vec2.dot(hull[i], v);
        const max_v = Vec2.dot(hull[p_top], v);

        const width = max_u - min_u;
        const height = max_v - min_v;
        const area = width * height;
        const perim = 2.0 * (width + height);

        const cu = 0.5 * (min_u + max_u);
        const cv = 0.5 * (min_v + max_v);
        const center = Vec2{
            .x = cu * u.x + cv * v.x,
            .y = cu * u.y + cv * v.y,
        };

        const cand = ObbResult{
            .area = area,
            .perimeter = perim,
            .center = center,
            .axis_u = u,
            .axis_v = v,
            .width = width,
            .height = height,
        };

        if (area < best_area.area) best_area = cand;
        if (perim < best_perim.perimeter) best_perim = cand;
    }

    return .{ .min_area = best_area, .min_perim = best_perim };
}

fn verifyObbContainsAll(obb: ObbResult, pts: []const Vec2) bool {
    const hw = obb.width * 0.5 + 1e-6;
    const hh = obb.height * 0.5 + 1e-6;
    for (pts) |p| {
        const d = Vec2.sub(p, obb.center);
        const lu = @abs(Vec2.dot(d, obb.axis_u));
        const lv = @abs(Vec2.dot(d, obb.axis_v));
        if (lu > hw or lv > hh) return false;
    }
    return true;
}

fn bruteForceMinArea(hull: []const Vec2) f64 {
    var best = math.inf(f64);
    const n = hull.len;
    for (0..n) |i| {
        const j = (i + 1) % n;
        const d = Vec2.sub(hull[j], hull[i]);
        const len = @sqrt(d.x * d.x + d.y * d.y);
        if (len <= 1e-15) continue;
        const u = Vec2{ .x = d.x / len, .y = d.y / len };
        const v = Vec2{ .x = -u.y, .y = u.x };
        var min_u = math.inf(f64);
        var max_u = -math.inf(f64);
        var min_v = math.inf(f64);
        var max_v = -math.inf(f64);
        for (hull) |p| {
            const pu = Vec2.dot(p, u);
            const pv = Vec2.dot(p, v);
            if (pu < min_u) min_u = pu;
            if (pu > max_u) max_u = pu;
            if (pv < min_v) min_v = pv;
            if (pv > max_v) max_v = pv;
        }
        const area = (max_u - min_u) * (max_v - min_v);
        if (area < best) best = area;
    }
    return best;
}

fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

fn quantizeMix(h: u64, val: f64) u64 {
    const q: i64 = @intFromFloat(@round(val * 100000.0));
    return fnvMix(h, @bitCast(q));
}

var heap_buf: [512 * 1024]u8 = undefined;

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    var rng: u64 = 0xCA11_BE12_2026_0001;
    var h: u64 = 14695981039346656037;

    // Run 8 diverse polygon/point-cloud test cases
    const counts = [_]usize{ 64, 180, 320, 512, 750, 1024, 1500, 2048 };
    for (counts, 0..) |count, case_idx| {
        fba.reset();
        var pts = alloc.alloc(Vec2, count) catch return 0xDEAD0001;

        const theta = @as(f64, @floatFromInt(case_idx)) * 0.41 + 0.27;
        const ct = @cos(theta);
        const st = @sin(theta);

        for (0..count) |k| {
            const frac = @as(f64, @floatFromInt(k)) / @as(f64, @floatFromInt(count));
            const ang = frac * 2.0 * math.pi;
            var lx: f64 = 0;
            var ly: f64 = 0;
            switch (case_idx % 4) {
                0 => {
                    // Anisotropic rotated superellipse
                    const r = 10.0 + 3.0 * @cos(3.0 * ang) + 1.5 * randUnit(&rng);
                    lx = r * @cos(ang) * 2.6;
                    ly = r * @sin(ang) * 0.65;
                },
                1 => {
                    // Starburst polygon
                    const r = 12.0 + 6.0 * @sin(7.0 * ang) + 2.0 * randUnit(&rng);
                    lx = r * @cos(ang);
                    ly = r * @sin(ang);
                },
                2 => {
                    // Gaussian-like central cluster via Box-Muller-like sum
                    const s1 = randUnit(&rng) + randUnit(&rng) + randUnit(&rng) - 1.5;
                    const s2 = randUnit(&rng) + randUnit(&rng) + randUnit(&rng) - 1.5;
                    lx = s1 * 18.0;
                    ly = s2 * 7.5;
                },
                else => {
                    // Crescent / banana shape
                    lx = 15.0 * @cos(ang);
                    ly = 4.5 * @sin(ang) + 3.2 * @cos(2.0 * ang);
                },
            }
            pts[k] = .{
                .x = lx * ct - ly * st + 12.5,
                .y = lx * st + ly * ct - 7.25,
            };
        }

        const hull = convexHullCcw(alloc, pts) catch return 0xDEAD0002;
        const res = rotatingCalipersMinArea(alloc, hull) catch return 0xDEAD0003;

        if (!verifyObbContainsAll(res.min_area, pts)) return 0xDEAD0004;
        if (!verifyObbContainsAll(res.min_perim, pts)) return 0xDEAD0005;

        // Cross-check against O(n^2) brute force
        const bf_area = bruteForceMinArea(hull);
        if (@abs(res.min_area.area - bf_area) > 1e-4 * (bf_area + 1.0)) {
            return 0xDEAD0006;
        }

        h = fnvMix(h, @intCast(hull.len));
        h = quantizeMix(h, res.min_area.area);
        h = quantizeMix(h, res.min_area.perimeter);
        h = quantizeMix(h, res.min_area.center.x);
        h = quantizeMix(h, res.min_area.center.y);
        h = quantizeMix(h, res.min_perim.perimeter);
    }

    return h;
}
