const std = @import("std");
const math = std.math;
const rb = @import("rb_tree.zig");
const Vec2 = rb.Vec2;
const Segment = rb.Segment;
const ActiveSegRbTree = rb.ActiveSegRbTree;
const NIL = rb.NIL;

const EndpointKind = enum(u1) {
    left = 0,
    right = 1,
};

const Event = struct {
    x: f64,
    y: f64,
    kind: EndpointKind,
    seg_id: usize,
};

fn eventLess(_: void, a: Event, b: Event) bool {
    if (a.x != b.x) return a.x < b.x;
    if (a.kind != b.kind) return @intFromEnum(a.kind) < @intFromEnum(b.kind);
    if (a.y != b.y) return a.y < b.y;
    return a.seg_id < b.seg_id;
}

inline fn orient(ax: f64, ay: f64, bx: f64, by: f64, cx: f64, cy: f64) f64 {
    return (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
}

inline fn onBox(ax: f64, ay: f64, bx: f64, by: f64, px: f64, py: f64) bool {
    return px >= @min(ax, bx) - 1e-12 and px <= @max(ax, bx) + 1e-12 and
        py >= @min(ay, by) - 1e-12 and py <= @max(ay, by) + 1e-12;
}

/// Checks if two polygon edges intersect illegally.
/// Adjacent edges are permitted to touch ONLY at their single shared polygon vertex.
fn polygonEdgesConflict(a: Segment, b: Segment, n: usize) bool {
    const adjacent = ((a.id + 1) % n == b.id) or ((b.id + 1) % n == a.id);

    const o1 = orient(a.lx, a.ly, a.rx, a.ry, b.lx, b.ly);
    const o2 = orient(a.lx, a.ly, a.rx, a.ry, b.rx, b.ry);
    const o3 = orient(b.lx, b.ly, b.rx, b.ry, a.lx, a.ly);
    const o4 = orient(b.lx, b.ly, b.rx, b.ry, a.rx, a.ry);

    const eps = 1e-11;

    if (adjacent) {
        // Adjacent edges conflict ONLY if collinear and overlapping (more than shared endpoint)
        if (@abs(o1) <= eps and @abs(o2) <= eps and @abs(o3) <= eps and @abs(o4) <= eps) {
            // Check dot product of directions from shared vertex, or overlap length
            const max_l = @max(a.lx, b.lx);
            const min_r = @min(a.rx, b.rx);
            if (min_r - max_l > 1e-9) return true;
            if (@abs(a.rx - a.lx) <= eps and @abs(b.rx - b.lx) <= eps) {
                const max_ly = @max(@min(a.ly, a.ry), @min(b.ly, b.ry));
                const min_ry = @min(@max(a.ly, a.ry), @max(b.ly, b.ry));
                if (min_ry - max_ly > 1e-9) return true;
            }
        }
        return false;
    }

    // Non-adjacent edges conflict on ANY proper intersection or collinear/endpoint touch
    const s1 = if (o1 > eps) @as(i32, 1) else if (o1 < -eps) @as(i32, -1) else @as(i32, 0);
    const s2 = if (o2 > eps) @as(i32, 1) else if (o2 < -eps) @as(i32, -1) else @as(i32, 0);
    const s3 = if (o3 > eps) @as(i32, 1) else if (o3 < -eps) @as(i32, -1) else @as(i32, 0);
    const s4 = if (o4 > eps) @as(i32, 1) else if (o4 < -eps) @as(i32, -1) else @as(i32, 0);

    if (s1 * s2 < 0 and s3 * s4 < 0) return true;
    if (s1 == 0 and onBox(a.lx, a.ly, a.rx, a.ry, b.lx, b.ly)) return true;
    if (s2 == 0 and onBox(a.lx, a.ly, a.rx, a.ry, b.rx, b.ry)) return true;
    if (s3 == 0 and onBox(b.lx, b.ly, b.rx, b.ry, a.lx, a.ly)) return true;
    if (s4 == 0 and onBox(b.lx, b.ly, b.rx, b.ry, a.rx, a.ry)) return true;
    return false;
}

const SweepOutcome = struct {
    is_simple: bool,
    events_processed: usize,
    rb_checks: usize,
};

fn shamosHoeyIsSimple(allocator: std.mem.Allocator, poly: []const Vec2) !SweepOutcome {
    const n = poly.len;
    if (n < 3) return .{ .is_simple = false, .events_processed = 0, .rb_checks = 0 };

    const segs = try allocator.alloc(Segment, n);
    const events = try allocator.alloc(Event, 2 * n);

    for (0..n) |i| {
        const p = poly[i];
        const q = poly[(i + 1) % n];
        const p_left = (p.x < q.x) or (p.x == q.x and p.y <= q.y);
        const l = if (p_left) p else q;
        const r = if (p_left) q else p;
        segs[i] = .{
            .id = i,
            .lx = l.x,
            .ly = l.y,
            .rx = r.x,
            .ry = r.y,
        };
        events[2 * i] = .{ .x = l.x, .y = l.y, .kind = .left, .seg_id = i };
        events[2 * i + 1] = .{ .x = r.x, .y = r.y, .kind = .right, .seg_id = i };
    }

    std.sort.pdq(Event, events, {}, eventLess);

    var tree = try ActiveSegRbTree.init(allocator, segs);
    var processed: usize = 0;
    var rb_checks: usize = 0;

    for (events, 0..) |ev, step| {
        processed += 1;
        if (ev.kind == .left) {
            const node = tree.insert(ev.seg_id, ev.x);
            const pred = tree.predecessor(node);
            const succ = tree.successor(node);
            if (pred != NIL) {
                if (polygonEdgesConflict(segs[ev.seg_id], segs[tree.nodes[pred].seg_id], n)) {
                    return .{ .is_simple = false, .events_processed = processed, .rb_checks = rb_checks };
                }
            }
            if (succ != NIL) {
                if (polygonEdgesConflict(segs[ev.seg_id], segs[tree.nodes[succ].seg_id], n)) {
                    return .{ .is_simple = false, .events_processed = processed, .rb_checks = rb_checks };
                }
            }
        } else {
            const node = tree.seg_to_node[ev.seg_id];
            if (node != NIL) {
                const pred = tree.predecessor(node);
                const succ = tree.successor(node);
                if (pred != NIL and succ != NIL) {
                    if (polygonEdgesConflict(segs[tree.nodes[pred].seg_id], segs[tree.nodes[succ].seg_id], n)) {
                        return .{ .is_simple = false, .events_processed = processed, .rb_checks = rb_checks };
                    }
                }
                tree.removeBySegId(ev.seg_id);
            }
        }

        if ((step & 31) == 0) {
            if (!tree.verifyRbInvariants()) {
                return error.InvalidRbTree;
            }
            rb_checks += 1;
        }
    }

    return .{ .is_simple = true, .events_processed = processed, .rb_checks = rb_checks };
}

fn bruteForceIsSimple(poly: []const Vec2) bool {
    const n = poly.len;
    var segs: [400]Segment = undefined;
    for (0..n) |i| {
        const p = poly[i];
        const q = poly[(i + 1) % n];
        const p_left = (p.x < q.x) or (p.x == q.x and p.y <= q.y);
        const l = if (p_left) p else q;
        const r = if (p_left) q else p;
        segs[i] = .{ .id = i, .lx = l.x, .ly = l.y, .rx = r.x, .ry = r.y };
    }
    for (0..n) |i| {
        for ((i + 1)..n) |j| {
            if (polygonEdgesConflict(segs[i], segs[j], n)) return false;
        }
    }
    return true;
}

fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

var heap_buf: [512 * 1024]u8 = undefined;

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();
    var h: u64 = 14695981039346656037;

    // 1. Simple 300-vertex concave star-fjord polygon
    {
        fba.reset();
        const n: usize = 300;
        const poly = alloc.alloc(Vec2, n) catch return 0xDEAD0001;
        for (0..n) |i| {
            const a = (@as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n))) * 2.0 * math.pi + 0.05;
            const r = 40.0 + 12.0 * @sin(a * 7.0) + 6.0 * @cos(a * 13.0);
            poly[i] = .{ .x = r * @cos(a), .y = r * @sin(a) };
        }
        const res = shamosHoeyIsSimple(alloc, poly) catch return 0xDEAD0002;
        if (!res.is_simple or !bruteForceIsSimple(poly)) return 0xDEAD0003;
        h = fnvMix(h, @intFromBool(res.is_simple));
        h = fnvMix(h, @intCast(res.events_processed));
        h = fnvMix(h, @intCast(res.rb_checks));
    }

    // 2. Simple 240-vertex radial spiral meander
    {
        fba.reset();
        const n: usize = 240;
        const poly = alloc.alloc(Vec2, n) catch return 0xDEAD0004;
        // Outer arm spiraling inward, then inner arm spiraling back out
        for (0..120) |i| {
            const t = @as(f64, @floatFromInt(i)) / 120.0;
            const ang = t * 4.5 * math.pi;
            const r = 8.0 + t * 32.0;
            poly[i] = .{ .x = r * @cos(ang), .y = r * @sin(ang) };
        }
        for (0..120) |i| {
            const t = @as(f64, @floatFromInt(119 - i)) / 120.0;
            const ang = t * 4.5 * math.pi;
            const r = 6.2 + t * 32.0;
            poly[120 + i] = .{ .x = r * @cos(ang), .y = r * @sin(ang) };
        }
        const res = shamosHoeyIsSimple(alloc, poly) catch return 0xDEAD0005;
        if (!res.is_simple or !bruteForceIsSimple(poly)) return 0xDEAD0006;
        h = fnvMix(h, @intFromBool(res.is_simple));
        h = fnvMix(h, @intCast(res.events_processed));
    }

    // 3. Self-intersecting 200-vertex polygon with deep single edge swap crossing
    {
        fba.reset();
        const n: usize = 200;
        const poly = alloc.alloc(Vec2, n) catch return 0xDEAD0007;
        for (0..n) |i| {
            const a = (@as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n))) * 2.0 * math.pi + 0.03;
            const r = 25.0 + 4.0 * @sin(a * 5.0);
            poly[i] = .{ .x = r * @cos(a), .y = r * @sin(a) };
        }
        // Swap vertices 90 and 91 to create a localized self-intersection
        const tmp = poly[90];
        poly[90] = poly[91];
        poly[91] = tmp;

        const res = shamosHoeyIsSimple(alloc, poly) catch return 0xDEAD0008;
        if (res.is_simple or bruteForceIsSimple(poly)) return 0xDEAD0009;
        h = fnvMix(h, @intFromBool(res.is_simple));
        h = fnvMix(h, @intCast(res.events_processed));
    }

    // 4. Self-intersecting pentagram star (10 vertices, classic crossings)
    {
        fba.reset();
        const n: usize = 10;
        const poly = alloc.alloc(Vec2, n) catch return 0xDEAD000A;
        for (0..n) |i| {
            const a = (@as(f64, @floatFromInt(i)) * 2.0 * math.pi * 3.0) / @as(f64, @floatFromInt(n));
            poly[i] = .{ .x = 15.0 * @cos(a), .y = 15.0 * @sin(a) };
        }
        const res = shamosHoeyIsSimple(alloc, poly) catch return 0xDEAD000B;
        if (res.is_simple or bruteForceIsSimple(poly)) return 0xDEAD000C;
        h = fnvMix(h, @intFromBool(res.is_simple));
        h = fnvMix(h, @intCast(res.events_processed));
    }

    // 5. Simple rectilinear orthogonal staircase/comb polygon (vertical & horizontal segments)
    {
        fba.reset();
        const teeth: usize = 24;
        const n: usize = teeth * 4 + 2;
        const poly = alloc.alloc(Vec2, n) catch return 0xDEAD000D;
        var idx: usize = 0;
        for (0..teeth) |t| {
            const x0 = @as(f64, @floatFromInt(t)) * 4.0;
            poly[idx] = .{ .x = x0, .y = 0.0 };
            idx += 1;
            poly[idx] = .{ .x = x0 + 2.0, .y = 0.0 };
            idx += 1;
            poly[idx] = .{ .x = x0 + 2.0, .y = 10.0 };
            idx += 1;
            poly[idx] = .{ .x = x0 + 4.0, .y = 10.0 };
            idx += 1;
        }
        poly[idx] = .{ .x = @as(f64, @floatFromInt(teeth)) * 4.0, .y = -5.0 };
        idx += 1;
        poly[idx] = .{ .x = 0.0, .y = -5.0 };
        idx += 1;

        const res = shamosHoeyIsSimple(alloc, poly) catch return 0xDEAD000E;
        if (!res.is_simple or !bruteForceIsSimple(poly)) return 0xDEAD000F;
        h = fnvMix(h, @intFromBool(res.is_simple));
        h = fnvMix(h, @intCast(res.events_processed));
    }

    // 6. Collinear fold-back edge overlap (adjacent edges folding back on each other)
    {
        fba.reset();
        const poly = [_]Vec2{
            .{ .x = 0.0, .y = 0.0 },
            .{ .x = 10.0, .y = 0.0 },
            .{ .x = 4.0, .y = 0.0 }, // Folds straight back over previous edge!
            .{ .x = 5.0, .y = 8.0 },
        };
        const res = shamosHoeyIsSimple(alloc, &poly) catch return 0xDEAD0010;
        if (res.is_simple or bruteForceIsSimple(&poly)) return 0xDEAD0011;
        h = fnvMix(h, @intFromBool(res.is_simple));
        h = fnvMix(h, @intCast(res.events_processed));
    }

    return h;
}
