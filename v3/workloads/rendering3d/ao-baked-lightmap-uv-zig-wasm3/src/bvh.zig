const m = @import("mesh.zig");
const Vec3 = m.Vec3;
const Triangle = m.Triangle;

pub const AABB = struct {
    min: Vec3,
    max: Vec3,

    pub fn empty() AABB {
        return .{
            .min = .{ .x = 1e30, .y = 1e30, .z = 1e30 },
            .max = .{ .x = -1e30, .y = -1e30, .z = -1e30 },
        };
    }

    pub fn expandPoint(self: *AABB, p: Vec3) void {
        if (p.x < self.min.x) self.min.x = p.x;
        if (p.y < self.min.y) self.min.y = p.y;
        if (p.z < self.min.z) self.min.z = p.z;
        if (p.x > self.max.x) self.max.x = p.x;
        if (p.y > self.max.y) self.max.y = p.y;
        if (p.z > self.max.z) self.max.z = p.z;
    }

    pub fn expandBox(self: *AABB, other: AABB) void {
        self.expandPoint(other.min);
        self.expandPoint(other.max);
    }

    pub fn hit(self: *const AABB, ro: Vec3, inv_rd: Vec3, t_max: f32) bool {
        const tx0 = (self.min.x - ro.x) * inv_rd.x;
        const tx1 = (self.max.x - ro.x) * inv_rd.x;
        var tmin = @min(tx0, tx1);
        var tmax = @max(tx0, tx1);

        const ty0 = (self.min.y - ro.y) * inv_rd.y;
        const ty1 = (self.max.y - ro.y) * inv_rd.y;
        tmin = @max(tmin, @min(ty0, ty1));
        tmax = @min(tmax, @max(ty0, ty1));

        const tz0 = (self.min.z - ro.z) * inv_rd.z;
        const tz1 = (self.max.z - ro.z) * inv_rd.z;
        tmin = @max(tmin, @min(tz0, tz1));
        tmax = @min(tmax, @max(tz0, tz1));

        return tmax >= @max(tmin, 0.0) and tmin <= t_max;
    }
};

pub const BVHNode = struct {
    bounds: AABB,
    left_or_first: u16,
    count: u16, // 0 => internal node, >0 => leaf
};

pub const BVH = struct {
    nodes: [m.MAX_TRIS * 2]BVHNode,
    tri_indices: [m.MAX_TRIS]u16,
    centroids: [m.MAX_TRIS]Vec3,
    tri_bounds: [m.MAX_TRIS]AABB,
    node_count: usize,

    pub fn build(self: *BVH, mesh: *const m.SceneMesh) void {
        const n = mesh.count;
        for (0..n) |i| {
            self.tri_indices[i] = @intCast(i);
            const t = mesh.tris[i];
            var box = AABB.empty();
            box.expandPoint(t.v0.pos);
            box.expandPoint(t.v1.pos);
            box.expandPoint(t.v2.pos);
            self.tri_bounds[i] = box;
            self.centroids[i] = .{
                .x = (t.v0.pos.x + t.v1.pos.x + t.v2.pos.x) * (1.0 / 3.0),
                .y = (t.v0.pos.y + t.v1.pos.y + t.v2.pos.y) * (1.0 / 3.0),
                .z = (t.v0.pos.z + t.v1.pos.z + t.v2.pos.z) * (1.0 / 3.0),
            };
        }
        self.node_count = 1;
        self.subdivide(0, 0, n);
    }

    fn subdivide(self: *BVH, node_idx: usize, start: usize, count: usize) void {
        var box = AABB.empty();
        var cent_box = AABB.empty();
        for (start..start + count) |i| {
            const ti = self.tri_indices[i];
            box.expandBox(self.tri_bounds[ti]);
            cent_box.expandPoint(self.centroids[ti]);
        }
        self.nodes[node_idx].bounds = box;

        if (count <= 2) {
            self.nodes[node_idx].left_or_first = @intCast(start);
            self.nodes[node_idx].count = @intCast(count);
            return;
        }

        const ext_x = cent_box.max.x - cent_box.min.x;
        const ext_y = cent_box.max.y - cent_box.min.y;
        const ext_z = cent_box.max.z - cent_box.min.z;

        var axis: u2 = 0;
        var mid: f32 = (cent_box.min.x + cent_box.max.x) * 0.5;
        if (ext_y > ext_x and ext_y >= ext_z) {
            axis = 1;
            mid = (cent_box.min.y + cent_box.max.y) * 0.5;
        } else if (ext_z > ext_x and ext_z >= ext_y) {
            axis = 2;
            mid = (cent_box.min.z + cent_box.max.z) * 0.5;
        }

        var i = start;
        var j = start + count;
        while (i < j) {
            const ti = self.tri_indices[i];
            const c = self.centroids[ti];
            const val = switch (axis) {
                0 => c.x,
                1 => c.y,
                else => c.z,
            };
            if (val < mid) {
                i += 1;
            } else {
                j -= 1;
                const tmp = self.tri_indices[i];
                self.tri_indices[i] = self.tri_indices[j];
                self.tri_indices[j] = tmp;
            }
        }

        var left_count = i - start;
        if (left_count == 0 or left_count == count) {
            left_count = count / 2;
        }

        const left_idx = self.node_count;
        const right_idx = self.node_count + 1;
        self.node_count += 2;

        self.nodes[node_idx].left_or_first = @intCast(left_idx);
        self.nodes[node_idx].count = 0;

        self.subdivide(left_idx, start, left_count);
        self.subdivide(right_idx, start + left_count, count - left_count);
    }

    fn hitTriangle(tri: *const Triangle, ro: Vec3, rd: Vec3, t_min: f32, t_max: f32) bool {
        const e1 = Vec3.sub(tri.v1.pos, tri.v0.pos);
        const e2 = Vec3.sub(tri.v2.pos, tri.v0.pos);
        const pvec = Vec3.cross(rd, e2);
        const det = Vec3.dot(e1, pvec);
        if (@abs(det) < 1e-7) return false;
        const inv_det = 1.0 / det;
        const tvec = Vec3.sub(ro, tri.v0.pos);
        const u = Vec3.dot(tvec, pvec) * inv_det;
        if (u < 0.0 or u > 1.0) return false;
        const qvec = Vec3.cross(tvec, e1);
        const v = Vec3.dot(rd, qvec) * inv_det;
        if (v < 0.0 or u + v > 1.0) return false;
        const t = Vec3.dot(e2, qvec) * inv_det;
        return t >= t_min and t <= t_max;
    }

    pub fn anyHit(self: *const BVH, mesh: *const m.SceneMesh, ro: Vec3, rd: Vec3, t_min: f32, t_max: f32) bool {
        const inv_rd = Vec3{
            .x = if (@abs(rd.x) > 1e-8) 1.0 / rd.x else 1e8,
            .y = if (@abs(rd.y) > 1e-8) 1.0 / rd.y else 1e8,
            .z = if (@abs(rd.z) > 1e-8) 1.0 / rd.z else 1e8,
        };

        var stack: [32]u16 = undefined;
        var sp: usize = 1;
        stack[0] = 0;

        while (sp > 0) {
            sp -= 1;
            const node = &self.nodes[stack[sp]];
            if (!node.bounds.hit(ro, inv_rd, t_max)) continue;

            if (node.count > 0) {
                const start: usize = node.left_or_first;
                const end: usize = start + node.count;
                for (start..end) |k| {
                    const ti = self.tri_indices[k];
                    if (hitTriangle(&mesh.tris[ti], ro, rd, t_min, t_max)) {
                        return true;
                    }
                }
            } else {
                const left_idx = node.left_or_first;
                stack[sp] = left_idx;
                stack[sp + 1] = left_idx + 1;
                sp += 2;
            }
        }
        return false;
    }
};
