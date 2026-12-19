const std = @import("std");

pub const Vec2 = extern struct {
    x: f32,
    y: f32,
};

pub const Aabb = extern struct {
    x0: f32,
    y0: f32,
    x1: f32,
    y1: f32,
};

pub const Circle = struct {
    cx: f32,
    cy: f32,
    r: f32,
};

pub extern "prm_mem" fn prm_mem_reset() void;
pub extern "prm_mem" fn prm_mem_upload_boxes(src_ptr: [*]const Aabb, num_boxes: u64) void;
pub extern "prm_mem" fn prm_segment_clear_slab(
    x0: f32,
    y0: f32,
    x1: f32,
    y1: f32,
    num_boxes: u64,
    margin: f32,
    steps: i32,
) i32;

pub const ARENA_W: f32 = 120.0;
pub const ARENA_H: f32 = 90.0;
pub const AGENT_RADIUS: f32 = 0.95;

pub const Arena = struct {
    boxes: []const Aabb,
    pillars: []const Circle,

    pub fn build(alloc: std.mem.Allocator) !Arena {
        // Multi-room tactical game map with walls, narrow doorways, choke corridors, and cover blocks
        const box_list = [_]Aabb{
            // Outer boundary strips
            .{ .x0 = 0.0, .y0 = 0.0, .x1 = 120.0, .y1 = 1.5 },
            .{ .x0 = 0.0, .y0 = 88.5, .x1 = 120.0, .y1 = 90.0 },
            .{ .x0 = 0.0, .y0 = 0.0, .x1 = 1.5, .y1 = 90.0 },
            .{ .x0 = 118.5, .y0 = 0.0, .x1 = 120.0, .y1 = 90.0 },
            // Vertical partition wall 1 (x = 34..37) with two doorways (y=16..24, y=62..72)
            .{ .x0 = 34.0, .y0 = 1.5, .x1 = 37.0, .y1 = 16.0 },
            .{ .x0 = 34.0, .y0 = 24.5, .x1 = 37.0, .y1 = 62.0 },
            .{ .x0 = 34.0, .y0 = 72.5, .x1 = 37.0, .y1 = 88.5 },
            // Vertical partition wall 2 (x = 80..83) with center + lower doorway
            .{ .x0 = 80.0, .y0 = 1.5, .x1 = 83.0, .y1 = 38.0 },
            .{ .x0 = 80.0, .y0 = 47.0, .x1 = 83.0, .y1 = 74.0 },
            .{ .x0 = 80.0, .y0 = 81.5, .x1 = 83.0, .y1 = 88.5 },
            // Central courtyard cross-baffle walls
            .{ .x0 = 48.0, .y0 = 42.0, .x1 = 68.0, .y1 = 46.0 },
            .{ .x0 = 56.0, .y0 = 20.0, .x1 = 60.0, .y1 = 34.0 },
            .{ .x0 = 56.0, .y0 = 56.0, .x1 = 60.0, .y1 = 72.0 },
            // Tactical cover crates in left & right wings
            .{ .x0 = 14.0, .y0 = 34.0, .x1 = 22.0, .y1 = 42.0 },
            .{ .x0 = 16.0, .y0 = 60.0, .x1 = 24.0, .y1 = 66.0 },
            .{ .x0 = 96.0, .y0 = 22.0, .x1 = 105.0, .y1 = 30.0 },
            .{ .x0 = 94.0, .y0 = 58.0, .x1 = 104.0, .y1 = 65.0 },
        };

        const pillar_list = [_]Circle{
            .{ .cx = 20.0, .cy = 18.0, .r = 3.2 },
            .{ .cx = 46.0, .cy = 14.0, .r = 3.0 },
            .{ .cx = 71.0, .cy = 24.0, .r = 3.5 },
            .{ .cx = 46.0, .cy = 74.0, .r = 3.2 },
            .{ .cx = 71.0, .cy = 68.0, .r = 3.5 },
            .{ .cx = 101.0, .cy = 44.0, .r = 4.0 },
            .{ .cx = 12.0, .cy = 78.0, .r = 2.8 },
            .{ .cx = 108.0, .cy = 80.0, .r = 2.8 },
        };

        const boxes = try alloc.dupe(Aabb, &box_list);
        const pillars = try alloc.dupe(Circle, &pillar_list);

        prm_mem_upload_boxes(boxes.ptr, boxes.len);
        return .{ .boxes = boxes, .pillars = pillars };
    }

    pub fn pointClear(self: Arena, x: f32, y: f32) bool {
        if (x < 1.5 + AGENT_RADIUS or x > ARENA_W - 1.5 - AGENT_RADIUS) return false;
        if (y < 1.5 + AGENT_RADIUS or y > ARENA_H - 1.5 - AGENT_RADIUS) return false;

        for (self.boxes) |b| {
            if (x >= b.x0 - AGENT_RADIUS and x <= b.x1 + AGENT_RADIUS and
                y >= b.y0 - AGENT_RADIUS and y <= b.y1 + AGENT_RADIUS)
            {
                return false;
            }
        }

        // Vectorized 4-pillar distance check using @Vector(4, f32)
        const px: @Vector(4, f32) = @splat(x);
        const py: @Vector(4, f32) = @splat(y);
        var i: usize = 0;
        while (i + 4 <= self.pillars.len) : (i += 4) {
            const cx: @Vector(4, f32) = .{
                self.pillars[i].cx,
                self.pillars[i + 1].cx,
                self.pillars[i + 2].cx,
                self.pillars[i + 3].cx,
            };
            const cy: @Vector(4, f32) = .{
                self.pillars[i].cy,
                self.pillars[i + 1].cy,
                self.pillars[i + 2].cy,
                self.pillars[i + 3].cy,
            };
            const rr: @Vector(4, f32) = .{
                (self.pillars[i].r + AGENT_RADIUS) * (self.pillars[i].r + AGENT_RADIUS),
                (self.pillars[i + 1].r + AGENT_RADIUS) * (self.pillars[i + 1].r + AGENT_RADIUS),
                (self.pillars[i + 2].r + AGENT_RADIUS) * (self.pillars[i + 2].r + AGENT_RADIUS),
                (self.pillars[i + 3].r + AGENT_RADIUS) * (self.pillars[i + 3].r + AGENT_RADIUS),
            };
            const dx = px - cx;
            const dy = py - cy;
            const d2 = dx * dx + dy * dy;
            if (@reduce(.Or, d2 <= rr)) return false;
        }
        while (i < self.pillars.len) : (i += 1) {
            const p = self.pillars[i];
            const dx = x - p.cx;
            const dy = y - p.cy;
            const r = p.r + AGENT_RADIUS;
            if (dx * dx + dy * dy <= r * r) return false;
        }
        return true;
    }

    pub fn segmentClear(self: Arena, a: Vec2, b: Vec2) bool {
        const dx = b.x - a.x;
        const dy = b.y - a.y;
        const dist = @sqrt(dx * dx + dy * dy);
        if (dist < 1e-4) return self.pointClear(a.x, a.y);

        const steps: i32 = @intFromFloat(@max(4.0, @ceil(dist / 0.85)));
        // Tail-recursive AABB march in secondary memory64
        if (prm_segment_clear_slab(a.x, a.y, b.x, b.y, self.boxes.len, AGENT_RADIUS, steps) == 0) {
            return false;
        }

        // Exact analytic segment-to-circle distance against pillars
        const len2 = dx * dx + dy * dy;
        for (self.pillars) |p| {
            const t = std.math.clamp(((p.cx - a.x) * dx + (p.cy - a.y) * dy) / len2, 0.0, 1.0);
            const qx = a.x + t * dx - p.cx;
            const qy = a.y + t * dy - p.cy;
            const r = p.r + AGENT_RADIUS;
            if (qx * qx + qy * qy <= r * r) return false;
        }
        return true;
    }
};
