const std = @import("std");

pub const Vec4f = @Vector(4, f32);

/// Axis-aligned bounding rectangle packed in a 128-bit SIMD vector:
/// lanes: [0]=min_x, [1]=min_y, [2]=max_x, [3]=max_y
pub const Rect = struct {
    v: Vec4f,

    pub fn init(min_x: f32, min_y: f32, max_x: f32, max_y: f32) Rect {
        return .{ .v = .{ min_x, min_y, max_x, max_y } };
    }

    pub fn empty() Rect {
        const inf = std.math.inf(f32);
        return .{ .v = .{ inf, inf, -inf, -inf } };
    }

    pub inline fn minX(self: Rect) f32 {
        return self.v[0];
    }
    pub inline fn minY(self: Rect) f32 {
        return self.v[1];
    }
    pub inline fn maxX(self: Rect) f32 {
        return self.v[2];
    }
    pub inline fn maxY(self: Rect) f32 {
        return self.v[3];
    }

    pub inline fn centerX(self: Rect) f32 {
        return (self.v[0] + self.v[2]) * 0.5;
    }
    pub inline fn centerY(self: Rect) f32 {
        return (self.v[1] + self.v[3]) * 0.5;
    }

    pub inline fn unionBox(self: Rect, other: Rect) Rect {
        const mins = @min(self.v, other.v);
        const maxs = @max(self.v, other.v);
        return .{
            .v = @shuffle(f32, mins, maxs, [4]i32{ 0, 1, ~@as(i32, 2), ~@as(i32, 3) }),
        };
    }

    pub inline fn intersects(self: Rect, other: Rect) bool {
        // Permute other to [max_x, max_y, min_x, min_y]
        const other_swapped = @shuffle(f32, other.v, other.v, [4]i32{ 2, 3, 0, 1 });
        // Check self.min <= other.max (lanes 0,1) and self.max >= other.min (lanes 2,3)
        const le_mask = self.v <= other_swapped;
        const ge_mask = self.v >= other_swapped;
        return le_mask[0] and le_mask[1] and ge_mask[2] and ge_mask[3];
    }

    pub inline fn area(self: Rect) f32 {
        const w = @max(0.0, self.v[2] - self.v[0]);
        const h = @max(0.0, self.v[3] - self.v[1]);
        return w * h;
    }

    pub inline fn minDistSq(self: Rect, px: f32, py: f32) f32 {
        const p: Vec4f = .{ px, py, px, py };
        const d1 = self.v - p; // [min_x - px, min_y - py, ...]
        const d2 = p - self.v; // [..., px - max_x, py - max_y]
        const zero: Vec4f = @splat(0.0);
        const dx = @max(0.0, @max(d1[0], d2[2]));
        const dy = @max(0.0, @max(d1[1], d2[3]));
        _ = zero;
        return dx * dx + dy * dy;
    }
};
