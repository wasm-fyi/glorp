const std = @import("std");
const scenes = @import("scenes.zig");

pub extern "trap_slab" fn trap_slab_reset() void;
pub extern "trap_slab" fn trap_slab_append(src_ptr: [*]const TrapRecord, count: u64) u64;
pub extern "trap_slab" fn trap_slab_integrate_slice(start: u64, count: u64) f64;

/// 32-byte trapezoid record archived into secondary memory64 `$trap_slab`
pub const TrapRecord = extern struct {
    top_y: f64,
    bot_y: f64,
    avg_width: f64,
    cx_mid: f64,
};

const EventKind = enum(u8) {
    stop = 0,
    intersection = 1,
    start = 2,
};

const Event = struct {
    y: i64,
    x: i64,
    kind: EventKind,
    e1: u32,
    e2: u32,
};

fn eventLess(a: Event, b: Event) bool {
    if (a.y != b.y) return a.y < b.y;
    if (a.x != b.x) return a.x < b.x;
    return @intFromEnum(a.kind) < @intFromEnum(b.kind);
}

const EventHeap = struct {
    items: []Event,
    len: usize,

    fn push(self: *EventHeap, ev: Event) void {
        if (self.len >= self.items.len) return;
        var idx = self.len;
        self.items[idx] = ev;
        self.len += 1;
        while (idx > 0) {
            const parent = (idx - 1) >> 1;
            if (eventLess(self.items[idx], self.items[parent])) {
                const tmp = self.items[idx];
                self.items[idx] = self.items[parent];
                self.items[parent] = tmp;
                idx = parent;
            } else break;
        }
    }

    fn pop(self: *EventHeap) ?Event {
        if (self.len == 0) return null;
        const top = self.items[0];
        self.len -= 1;
        if (self.len > 0) {
            self.items[0] = self.items[self.len];
            var idx: usize = 0;
            while (true) {
                const left = idx * 2 + 1;
                const right = left + 1;
                var smallest = idx;
                if (left < self.len and eventLess(self.items[left], self.items[smallest])) {
                    smallest = left;
                }
                if (right < self.len and eventLess(self.items[right], self.items[smallest])) {
                    smallest = right;
                }
                if (smallest == idx) break;
                const tmp = self.items[idx];
                self.items[idx] = self.items[smallest];
                self.items[smallest] = tmp;
                idx = smallest;
            }
        }
        return top;
    }
};

const SweepEdge = struct {
    raw: scenes.RawEdge,
    dx: i128,
    dy: i128,
    deferred_top: i64,
    has_trap: bool,
};

inline fn evalEdgeX(e: SweepEdge, y: i64) f64 {
    const t = @as(f64, @floatFromInt(y - e.raw.p1y)) / @as(f64, @floatFromInt(e.dy));
    return (@as(f64, @floatFromInt(e.raw.p1x)) + t * @as(f64, @floatFromInt(e.dx))) / scenes.FP_SCALE;
}

/// Exact rational comparison of x(y) on two downward edges (dy > 0), with slope tie-breaker just below y
fn edgeLessAtY(edges: []const SweepEdge, a_idx: u32, b_idx: u32, y: i64) bool {
    const a = edges[a_idx];
    const b = edges[b_idx];

    // xa(y) * dy_a = p1x_a * dy_a + (y - p1y_a) * dx_a
    const num_a: i128 = @as(i128, a.raw.p1x) * a.dy + @as(i128, y - a.raw.p1y) * a.dx;
    const num_b: i128 = @as(i128, b.raw.p1x) * b.dy + @as(i128, y - b.raw.p1y) * b.dx;

    const lhs = num_a * b.dy;
    const rhs = num_b * a.dy;
    if (lhs != rhs) return lhs < rhs;

    // Tie-break by inverse slope dx/dy (ordering right below y)
    const slope_lhs = a.dx * b.dy;
    const slope_rhs = b.dx * a.dy;
    if (slope_lhs != slope_rhs) return slope_lhs < slope_rhs;
    return a_idx < b_idx;
}

/// Computes interior crossing of edges a and b strictly below `min_y` (and <= min(p2y_a, p2y_b))
fn intersectEdgesBelow(edges: []const SweepEdge, a_idx: u32, b_idx: u32, min_y: i64) ?struct { x: i64, y: i64 } {
    const a = edges[a_idx];
    const b = edges[b_idx];

    const den = a.dx * b.dy - a.dy * b.dx;
    if (den == 0) return null; // parallel

    const rx: i128 = @as(i128, b.raw.p1x) - @as(i128, a.raw.p1x);
    const ry: i128 = @as(i128, b.raw.p1y) - @as(i128, a.raw.p1y);
    const num_t = rx * b.dy - ry * b.dx;

    // t = num_t / den in (0, 1)
    if (den > 0) {
        if (num_t <= 0 or num_t >= den) return null;
    } else {
        if (num_t >= 0 or num_t <= den) return null;
    }

    const num_u = rx * a.dy - ry * a.dx;
    if (den > 0) {
        if (num_u <= 0 or num_u >= den) return null;
    } else {
        if (num_u >= 0 or num_u <= den) return null;
    }

    const iy_i128 = @as(i128, a.raw.p1y) + @divTrunc(num_t * a.dy, den);
    const ix_i128 = @as(i128, a.raw.p1x) + @divTrunc(num_t * a.dx, den);
    const iy: i64 = @intCast(iy_i128);
    const ix: i64 = @intCast(ix_i128);

    const max_y = @min(a.raw.p2y, b.raw.p2y);
    if (iy <= min_y or iy >= max_y) return null;
    return .{ .x = ix, .y = iy };
}

pub const TessResult = struct {
    num_input_edges: u32,
    num_intersections: u32,
    num_trapezoids: u32,
    slab_area_nonzero: f64,
    slab_area_evenodd: f64,
    trap_hash: u64,
};

pub fn tessellateScene(
    alloc: std.mem.Allocator,
    raw_edges: []const scenes.RawEdge,
    slab_offset: u64,
    even_odd: bool,
) !TessResult {
    const ne = raw_edges.len;
    const edges = try alloc.alloc(SweepEdge, ne);
    for (0..ne) |i| {
        const re = raw_edges[i];
        edges[i] = .{
            .raw = re,
            .dx = @as(i128, re.p2x) - @as(i128, re.p1x),
            .dy = @as(i128, re.p2y) - @as(i128, re.p1y),
            .deferred_top = 0,
            .has_trap = false,
        };
    }

    const max_events: usize = ne * 16 + 256;
    const ev_buf = try alloc.alloc(Event, max_events);
    var heap = EventHeap{ .items = ev_buf, .len = 0 };

    for (0..ne) |i| {
        heap.push(.{ .y = edges[i].raw.p1y, .x = edges[i].raw.p1x, .kind = .start, .e1 = @intCast(i), .e2 = 0 });
        heap.push(.{ .y = edges[i].raw.p2y, .x = edges[i].raw.p2x, .kind = .stop, .e1 = @intCast(i), .e2 = 0 });
    }

    const active = try alloc.alloc(u32, ne + 4);
    var active_len: usize = 0;

    // Pairwise seen-intersection deduplication table
    const seen_cap = ne * ne;
    const seen = try alloc.alloc(u8, seen_cap);
    @memset(seen, 0);

    const max_traps: usize = 4096;
    const trap_buf = try alloc.alloc(TrapRecord, max_traps);
    var trap_len: usize = 0;

    var num_intersections: u32 = 0;
    var trap_hash: u64 = 0xcbf29ce484222325;

    const tryEnqueueCross = struct {
        fn call(
            ed: []const SweepEdge,
            hp: *EventHeap,
            sn: []u8,
            stride: usize,
            a: u32,
            b: u32,
            cur_y: i64,
        ) void {
            const lo = @min(a, b);
            const hi = @max(a, b);
            const key = @as(usize, lo) * stride + @as(usize, hi);
            if (sn[key] != 0) return;
            if (intersectEdgesBelow(ed, a, b, cur_y)) |pt| {
                sn[key] = 1;
                hp.push(.{ .y = pt.y, .x = pt.x, .kind = .intersection, .e1 = a, .e2 = b });
            }
        }
    }.call;

    const flushTrapsAtY = struct {
        fn call(
            ed: []SweepEdge,
            act: []const u32,
            alen: usize,
            y: i64,
            eo: bool,
            tbuf: []TrapRecord,
            tlen: *usize,
            thash: *u64,
        ) void {
            var winding: i32 = 0;
            var left_idx: ?u32 = null;

            for (0..alen) |k| {
                const eid = act[k];
                const prev_in = if (eo) ((winding & 1) != 0) else (winding != 0);
                winding += ed[eid].raw.dir;
                const now_in = if (eo) ((winding & 1) != 0) else (winding != 0);

                if (!prev_in and now_in) {
                    left_idx = eid;
                } else if (prev_in and !now_in) {
                    if (left_idx) |lid| {
                        // Emit trapezoid between lid and eid if both span above y
                        if (ed[lid].has_trap and ed[eid].has_trap) {
                            const top_y = @max(ed[lid].deferred_top, ed[eid].deferred_top);
                            if (y > top_y and tlen.* < tbuf.len) {
                                const lx_top = evalEdgeX(ed[lid], top_y);
                                const lx_bot = evalEdgeX(ed[lid], y);
                                const rx_top = evalEdgeX(ed[eid], top_y);
                                const rx_bot = evalEdgeX(ed[eid], y);
                                const top_f = @as(f64, @floatFromInt(top_y)) / scenes.FP_SCALE;
                                const bot_f = @as(f64, @floatFromInt(y)) / scenes.FP_SCALE;
                                const avg_w = 0.5 * ((rx_top - lx_top) + (rx_bot - lx_bot));
                                const cx = 0.25 * (lx_top + rx_top + lx_bot + rx_bot);
                                tbuf[tlen.*] = .{
                                    .top_y = top_f,
                                    .bot_y = bot_f,
                                    .avg_width = avg_w,
                                    .cx_mid = cx,
                                };
                                tlen.* += 1;

                                const qa: i64 = @intFromFloat(@round(avg_w * 100.0));
                                const qy: i64 = @intFromFloat(@round((bot_f - top_f) * 100.0));
                                thash.* = (thash.* ^ @as(u64, @bitCast(qa))) *% 0x100000001b3;
                                thash.* = (thash.* ^ @as(u64, @bitCast(qy))) *% 0x100000001b3;
                            }
                        }
                        ed[lid].deferred_top = y;
                        ed[eid].deferred_top = y;
                        ed[lid].has_trap = true;
                        ed[eid].has_trap = true;
                    }
                    left_idx = null;
                }
            }
        }
    }.call;

    while (heap.len > 0) {
        const current_y = heap.items[0].y;

        // Flush any completed trapezoids at current_y before modifying active list
        flushTrapsAtY(edges, active, active_len, current_y, even_odd, trap_buf, &trap_len, &trap_hash);

        // Process all events sharing current_y
        while (heap.len > 0 and heap.items[0].y == current_y) {
            const ev = heap.pop().?;
            switch (ev.kind) {
                .stop => {
                    var pos: ?usize = null;
                    for (0..active_len) |k| {
                        if (active[k] == ev.e1) {
                            pos = k;
                            break;
                        }
                    }
                    if (pos) |p| {
                        for (p..active_len - 1) |k| active[k] = active[k + 1];
                        active_len -= 1;
                        if (p > 0 and p < active_len) {
                            tryEnqueueCross(edges, &heap, seen, ne, active[p - 1], active[p], current_y);
                        }
                    }
                    edges[ev.e1].has_trap = false;
                },
                .intersection => {
                    num_intersections += 1;
                    // Find ev.e1 and ev.e2 in active list and swap if adjacent
                    var p1: ?usize = null;
                    var p2: ?usize = null;
                    for (0..active_len) |k| {
                        if (active[k] == ev.e1) p1 = k;
                        if (active[k] == ev.e2) p2 = k;
                    }
                    if (p1 != null and p2 != null) {
                        const idx1 = p1.?;
                        const idx2 = p2.?;
                        const lo = @min(idx1, idx2);
                        const hi = @max(idx1, idx2);
                        if (hi == lo + 1) {
                            const tmp = active[lo];
                            active[lo] = active[hi];
                            active[hi] = tmp;
                            if (lo > 0) {
                                tryEnqueueCross(edges, &heap, seen, ne, active[lo - 1], active[lo], current_y);
                            }
                            if (hi + 1 < active_len) {
                                tryEnqueueCross(edges, &heap, seen, ne, active[hi], active[hi + 1], current_y);
                            }
                        }
                    }
                },
                .start => {
                    edges[ev.e1].deferred_top = current_y;
                    edges[ev.e1].has_trap = true;
                    var ins: usize = active_len;
                    for (0..active_len) |k| {
                        if (edgeLessAtY(edges, ev.e1, active[k], current_y)) {
                            ins = k;
                            break;
                        }
                    }
                    var k = active_len;
                    while (k > ins) : (k -= 1) {
                        active[k] = active[k - 1];
                    }
                    active[ins] = ev.e1;
                    active_len += 1;

                    if (ins > 0) {
                        tryEnqueueCross(edges, &heap, seen, ne, active[ins - 1], active[ins], current_y);
                    }
                    if (ins + 1 < active_len) {
                        tryEnqueueCross(edges, &heap, seen, ne, active[ins], active[ins + 1], current_y);
                    }
                },
            }
        }

        // Re-establish active edge tops at current_y after topology changes
        for (0..active_len) |k| {
            edges[active[k]].deferred_top = current_y;
            edges[active[k]].has_trap = true;
        }
    }

    var slab_area: f64 = 0.0;
    if (trap_len > 0) {
        _ = trap_slab_append(trap_buf.ptr, @intCast(trap_len));
        slab_area = trap_slab_integrate_slice(slab_offset, @intCast(trap_len));
    }

    return .{
        .num_input_edges = @intCast(ne),
        .num_intersections = num_intersections,
        .num_trapezoids = @intCast(trap_len),
        .slab_area_nonzero = if (!even_odd) slab_area else 0.0,
        .slab_area_evenodd = if (even_odd) slab_area else 0.0,
        .trap_hash = trap_hash,
    };
}
