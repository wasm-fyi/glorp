const std = @import("std");
const scene = @import("scene.zig");

const Vec2 = scene.Vec2;
const Segment = scene.Segment;

const EPS: f64 = 1e-9;

const EventKind = enum(u8) {
    start = 0,
    end = 1,
};

const Event = struct {
    angle: f64,
    x: f64,
    y: f64,
    dist2: f64,
    seg_id: u32,
    kind: EventKind,
};

const LocalSeg = struct {
    a: Vec2,
    b: Vec2,
};

inline fn cross2(a: Vec2, b: Vec2) f64 {
    return a.x * b.y - a.y * b.x;
}

fn orient(a: Vec2, b: Vec2, c: Vec2) f64 {
    return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
}

/// Ray intersection of ray from origin (0,0) at direction `(cos(theta), sin(theta))` with segment `seg`.
fn raySegDistance(seg: LocalSeg, dir: Vec2) f64 {
    const ab = Vec2{ .x = seg.b.x - seg.a.x, .y = seg.b.y - seg.a.y };
    const denom = cross2(dir, ab);
    if (@abs(denom) < 1e-12) {
        // Collinear or parallel: fallback to midpoint projection
        const mx = 0.5 * (seg.a.x + seg.b.x);
        const my = 0.5 * (seg.a.y + seg.b.y);
        return mx * dir.x + my * dir.y;
    }
    const t = cross2(seg.a, ab) / denom;
    if (t < 0.0) return 1e18;
    return t;
}

fn raySegPoint(seg: LocalSeg, dir: Vec2) Vec2 {
    const d = raySegDistance(seg, dir);
    return .{ .x = dir.x * d, .y = dir.y * d };
}

/// Returns true if `segA` is strictly closer to the origin (0,0) than `segB` along the
/// shared sweep ray passing through `(eval_angle)` (or using geometric sidedness).
fn segCloserAtAngle(segs: []const LocalSeg, id_a: u32, id_b: u32, eval_angle: f64) bool {
    if (id_a == id_b) return false;
    const sa = segs[id_a];
    const sb = segs[id_b];
    const dir = Vec2{ .x = @cos(eval_angle), .y = @sin(eval_angle) };
    const da = raySegDistance(sa, dir);
    const db = raySegDistance(sb, dir);
    if (@abs(da - db) > 1e-7) {
        return da < db;
    }
    // Tie-breaker using midpoint orientation when endpoints meet
    const mid_b = Vec2{ .x = 0.5 * (sb.a.x + sb.b.x), .y = 0.5 * (sb.a.y + sb.b.y) };
    const o = orient(sa.a, sa.b, mid_b) * orient(sa.a, sa.b, .{ .x = 0.0, .y = 0.0 });
    if (o > 1e-9) return true;
    if (o < -1e-9) return false;
    return id_a < id_b;
}

fn eventLessThan(_: void, a: Event, b: Event) bool {
    if (@abs(a.angle - b.angle) > 1e-11) {
        return a.angle < b.angle;
    }
    if (a.kind != b.kind) {
        return a.kind == .start;
    }
    if (@abs(a.dist2 - b.dist2) > 1e-9) {
        return a.dist2 < b.dist2;
    }
    return a.seg_id < b.seg_id;
}

/// Active segment ordered set maintained in sorted front-to-back depth order along the sweep ray.
const ActiveSet = struct {
    items: std.ArrayList(u32),
    segs: []const LocalSeg,

    fn init(segs: []const LocalSeg) ActiveSet {
        return .{ .items = .empty, .segs = segs };
    }

    fn insert(self: *ActiveSet, alloc: std.mem.Allocator, seg_id: u32, eval_angle: f64) !void {
        // Binary-search insertion point using front-to-back segment ordering
        var lo: usize = 0;
        var hi: usize = self.items.items.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            if (segCloserAtAngle(self.segs, self.items.items[mid], seg_id, eval_angle)) {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        try self.items.insert(alloc, lo, seg_id);
    }

    fn remove(self: *ActiveSet, seg_id: u32) void {
        for (self.items.items, 0..) |id, idx| {
            if (id == seg_id) {
                _ = self.items.orderedRemove(idx);
                return;
            }
        }
    }

    fn nearest(self: *const ActiveSet) ?u32 {
        if (self.items.items.len == 0) return null;
        return self.items.items[0];
    }
};

/// Normalizes segments relative to `origin`, removes zero-length/collinear-with-origin segments,
/// splits any segment crossing the negative X-axis (`y == 0, x < 0`) into two so every segment
/// spans a clean angular interval inside `[-pi, pi]`, and ensures `a` is the CCW start endpoint.
fn prepareSegments(alloc: std.mem.Allocator, origin: Vec2, raw: []const Segment) ![]LocalSeg {
    var out: std.ArrayList(LocalSeg) = .empty;
    for (raw) |s| {
        const a = Vec2{ .x = s.a.x - origin.x, .y = s.a.y - origin.y };
        const b = Vec2{ .x = s.b.x - origin.x, .y = s.b.y - origin.y };
        const c = cross2(a, b);
        if (@abs(c) < 1e-8) continue; // Collinear with origin -> invisible edge

        // Check if segment crosses negative X-axis (y signs differ and intersection x < 0)
        if ((a.y > EPS and b.y < -EPS) or (a.y < -EPS and b.y > EPS)) {
            const t = a.y / (a.y - b.y);
            const ix = a.x + t * (b.x - a.x);
            if (ix < -EPS) {
                // Split into upper half (y >= 0) and lower half (y <= 0)
                const split_hi = Vec2{ .x = ix, .y = 1e-11 };
                const split_lo = Vec2{ .x = ix, .y = -1e-11 };
                if (a.y > 0.0) {
                    try pushOriented(&out, alloc, a, split_hi);
                    try pushOriented(&out, alloc, split_lo, b);
                } else {
                    try pushOriented(&out, alloc, split_lo, a);
                    try pushOriented(&out, alloc, b, split_hi);
                }
                continue;
            }
        }
        try pushOriented(&out, alloc, a, b);
    }
    return try out.toOwnedSlice(alloc);
}

fn pushOriented(out: *std.ArrayList(LocalSeg), alloc: std.mem.Allocator, p: Vec2, q: Vec2) !void {
    if (cross2(p, q) >= 0.0) {
        try out.append(alloc, .{ .a = p, .b = q });
    } else {
        try out.append(alloc, .{ .a = q, .b = p });
    }
}

pub fn buildVisibilityPolygon(alloc: std.mem.Allocator, sc: scene.Scene) ![]Vec2 {
    const segs = try prepareSegments(alloc, sc.origin, sc.segments);
    var events: std.ArrayList(Event) = .empty;
    try events.ensureTotalCapacity(alloc, segs.len * 2);

    for (segs, 0..) |s, idx| {
        const ang_a = std.math.atan2(s.a.y, s.a.x);
        const ang_b = std.math.atan2(s.b.y, s.b.x);
        events.appendAssumeCapacity(.{
            .angle = ang_a,
            .x = s.a.x,
            .y = s.a.y,
            .dist2 = s.a.x * s.a.x + s.a.y * s.a.y,
            .seg_id = @intCast(idx),
            .kind = .start,
        });
        events.appendAssumeCapacity(.{
            .angle = ang_b,
            .x = s.b.x,
            .y = s.b.y,
            .dist2 = s.b.x * s.b.x + s.b.y * s.b.y,
            .seg_id = @intCast(idx),
            .kind = .end,
        });
    }

    std.sort.pdq(Event, events.items, {}, eventLessThan);

    var active = ActiveSet.init(segs);
    var poly: std.ArrayList(Vec2) = .empty;

    // Seed any segments crossing the initial ray angle (-pi + eps)
    const init_angle = -std.math.pi + 1e-6;
    for (segs, 0..) |s, idx| {
        const ang_a = std.math.atan2(s.a.y, s.a.x);
        const ang_b = std.math.atan2(s.b.y, s.b.x);
        if (ang_a > ang_b) {
            try active.insert(alloc, @intCast(idx), init_angle);
        }
    }

    var i: usize = 0;
    while (i < events.items.len) {
        const batch_angle = events.items[i].angle;
        var j = i;
        while (j < events.items.len and @abs(events.items[j].angle - batch_angle) <= 1e-11) : (j += 1) {}

        const prev_nearest = active.nearest();
        const dir = Vec2{ .x = @cos(batch_angle), .y = @sin(batch_angle) };

        // Emit point on previous nearest segment before updating active set
        if (prev_nearest) |pid| {
            const pt = raySegPoint(segs[pid], dir);
            try appendDedup(&poly, alloc, pt, sc.origin);
        }

        // Apply all ends, then all starts at this sweep angle
        for (events.items[i..j]) |ev| {
            if (ev.kind == .end) {
                active.remove(ev.seg_id);
            }
        }
        const eval_ang = @min(std.math.pi - 1e-6, batch_angle + 1e-5);
        for (events.items[i..j]) |ev| {
            if (ev.kind == .start) {
                try active.insert(alloc, ev.seg_id, eval_ang);
            }
        }

        const new_nearest = active.nearest();
        if (new_nearest != prev_nearest) {
            if (new_nearest) |nid| {
                const pt = raySegPoint(segs[nid], dir);
                try appendDedup(&poly, alloc, pt, sc.origin);
            }
        }

        i = j;
    }

    return try poly.toOwnedSlice(alloc);
}

fn appendDedup(poly: *std.ArrayList(Vec2), alloc: std.mem.Allocator, rel: Vec2, origin: Vec2) !void {
    const world = Vec2{ .x = rel.x + origin.x, .y = rel.y + origin.y };
    if (poly.items.len > 0) {
        const last = poly.items[poly.items.len - 1];
        const dx = world.x - last.x;
        const dy = world.y - last.y;
        if (dx * dx + dy * dy < 1e-8) return;
    }
    try poly.append(alloc, world);
}
