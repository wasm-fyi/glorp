const std = @import("std");
const v3 = @import("vec3.zig");
const Vec3 = v3.Vec3;
const Aabb = v3.Aabb;

// Multi-memory extern functions backed by Memory 1 ($col_mem in collision_bank_mem64.wat)
pub extern "colbank" fn cb_reset() void;
pub extern "colbank" fn cb_store_bvh_node(idx: u32, src_ptr: u64) void;
pub extern "colbank" fn cb_aabb_overlap(idx_a: u32, idx_b: u32) i32;
pub extern "colbank" fn cb_push_contact(src_ptr: u64) u32;
pub extern "colbank" fn cb_bank_digest() u64;

/// 64-byte Memory64 BVH node layout mirrored identically in Memory 1 ($col_mem).
pub const BankBvhNode = extern struct {
    min_x: f64,
    min_y: f64,
    min_z: f64,
    max_x: f64,
    max_y: f64,
    max_z: f64,
    left: i32,
    right: i32,
    tri_idx: i32,
    count: i32,
};

/// 64-byte continuous contact manifold record stored in Memory 1 ($col_mem).
pub const BankContactRecord = extern struct {
    toi: f64,
    w0: f64,
    w1: f64,
    nx: f64,
    ny: f64,
    kind: u32,
    i0: u32,
    i1: u32,
    i2: u32,
    i3: u32,
    step_id: u32,
};

comptime {
    if (@sizeOf(BankBvhNode) != 64) @compileError("BankBvhNode must be 64 bytes");
    if (@sizeOf(BankContactRecord) != 64) @compileError("BankContactRecord must be 64 bytes");
}

pub const TriPrimitive = struct {
    tri_idx: u32,
    morton: u32,
    box: Aabb,
};

pub const TriPair = struct {
    a: u32,
    b: u32,
};

/// Expands a 10-bit integer into 30 bits by inserting 2 zeros after each bit.
fn expandBits10(v_in: u32) u32 {
    var v = v_in & 0x3ff;
    v = (v | (v << 16)) & 0x030000ff;
    v = (v | (v << 8)) & 0x0300f00f;
    v = (v | (v << 4)) & 0x030c30c3;
    v = (v | (v << 2)) & 0x09249249;
    return v;
}

fn morton3D(p: Vec3, world: Aabb) u32 {
    const ext = world.max.sub(world.min);
    const nx = if (ext.x > 1.0e-9) std.math.clamp((p.x - world.min.x) / ext.x, 0.0, 0.999999) else 0.5;
    const ny = if (ext.y > 1.0e-9) std.math.clamp((p.y - world.min.y) / ext.y, 0.0, 0.999999) else 0.5;
    const nz = if (ext.z > 1.0e-9) std.math.clamp((p.z - world.min.z) / ext.z, 0.0, 0.999999) else 0.5;
    const ix: u32 = @intFromFloat(nx * 1024.0);
    const iy: u32 = @intFromFloat(ny * 1024.0);
    const iz: u32 = @intFromFloat(nz * 1024.0);
    return (expandBits10(ix) << 2) | (expandBits10(iy) << 1) | expandBits10(iz);
}

fn primLessThan(_: void, a: TriPrimitive, b: TriPrimitive) bool {
    if (a.morton != b.morton) return a.morton < b.morton;
    return a.tri_idx < b.tri_idx;
}

pub const DynamicBvh = struct {
    nodes: []BankBvhNode,
    prims: []TriPrimitive,
    node_count: u32,
    root: i32,

    pub fn init(alloc: std.mem.Allocator, max_tris: usize) !DynamicBvh {
        const nodes = try alloc.alloc(BankBvhNode, max_tris * 2 + 4);
        const prims = try alloc.alloc(TriPrimitive, max_tris);
        return .{
            .nodes = nodes,
            .prims = prims,
            .node_count = 0,
            .root = -1,
        };
    }

    /// Rebuilds the swept-AABB BVH over moving triangles `[x0, x1]` padded by `thickness`,
    /// Morton-sorts primitives via `std.sort.pdq`, and uploads every node into Memory 1 `$col_mem`.
    pub fn buildSwept(
        self: *DynamicBvh,
        tris: []const [3]u32,
        pos0: []const Vec3,
        pos1: []const Vec3,
        thickness: f64,
    ) void {
        const n = tris.len;
        if (n == 0) {
            self.node_count = 0;
            self.root = -1;
            return;
        }

        var world = Aabb.empty();
        for (tris, 0..) |tri, ti| {
            var box = Aabb.empty();
            box.expandPoint(pos0[tri[0]]);
            box.expandPoint(pos0[tri[1]]);
            box.expandPoint(pos0[tri[2]]);
            box.expandPoint(pos1[tri[0]]);
            box.expandPoint(pos1[tri[1]]);
            box.expandPoint(pos1[tri[2]]);
            const padded = box.pad(thickness);
            self.prims[ti] = .{
                .tri_idx = @intCast(ti),
                .morton = 0,
                .box = padded,
            };
            world.expandPoint(padded.centroid());
        }

        for (self.prims[0..n]) |*pr| {
            pr.morton = morton3D(pr.box.centroid(), world);
        }

        std.sort.pdq(TriPrimitive, self.prims[0..n], {}, primLessThan);

        self.node_count = 0;
        self.root = self.buildRecursive(0, @intCast(n));
    }

    fn buildRecursive(self: *DynamicBvh, start: u32, end: u32) i32 {
        const idx = self.node_count;
        self.node_count += 1;

        const count = end - start;
        if (count == 1) {
            const pr = self.prims[start];
            self.nodes[idx] = .{
                .min_x = pr.box.min.x,
                .min_y = pr.box.min.y,
                .min_z = pr.box.min.z,
                .max_x = pr.box.max.x,
                .max_y = pr.box.max.y,
                .max_z = pr.box.max.z,
                .left = -1,
                .right = -1,
                .tri_idx = @intCast(pr.tri_idx),
                .count = 1,
            };
            cb_store_bvh_node(idx, @intFromPtr(&self.nodes[idx]));
            return @intCast(idx);
        }

        // Split by Morton-code highest differing bit (falling back to median)
        const first_code = self.prims[start].morton;
        const last_code = self.prims[end - 1].morton;
        var mid: u32 = start + count / 2;
        if (first_code != last_code) {
            const common_prefix = @clz(first_code ^ last_code);
            var lo: u32 = start;
            var hi: u32 = end - 1;
            while (lo + 1 < hi) {
                const m = lo + (hi - lo) / 2;
                if (@clz(first_code ^ self.prims[m].morton) > common_prefix) {
                    lo = m;
                } else {
                    hi = m;
                }
            }
            mid = lo + 1;
            if (mid <= start or mid >= end) {
                mid = start + count / 2;
            }
        }

        const left_idx = self.buildRecursive(start, mid);
        const right_idx = self.buildRecursive(mid, end);

        const ln = self.nodes[@intCast(left_idx)];
        const rn = self.nodes[@intCast(right_idx)];
        self.nodes[idx] = .{
            .min_x = @min(ln.min_x, rn.min_x),
            .min_y = @min(ln.min_y, rn.min_y),
            .min_z = @min(ln.min_z, rn.min_z),
            .max_x = @max(ln.max_x, rn.max_x),
            .max_y = @max(ln.max_y, rn.max_y),
            .max_z = @max(ln.max_z, rn.max_z),
            .left = left_idx,
            .right = right_idx,
            .tri_idx = -1,
            .count = @intCast(count),
        };
        cb_store_bvh_node(idx, @intFromPtr(&self.nodes[idx]));
        return @intCast(idx);
    }

    /// Iterative self-collision BVH traversal that delegates swept-AABB overlap tests
    /// directly to Memory 1 ($col_mem) via `cb_aabb_overlap`, emitting all overlapping
    /// non-adjacent triangle pairs into `pairs_out`.
    pub fn collectSelfOverlapPairs(
        self: *const DynamicBvh,
        tris: []const [3]u32,
        pairs_out: []TriPair,
    ) usize {
        if (self.root < 0) return 0;

        var stack: [512]struct { a: u32, b: u32 } = undefined;
        var sp: usize = 0;
        var out_len: usize = 0;

        stack[sp] = .{ .a = @intCast(self.root), .b = @intCast(self.root) };
        sp += 1;

        while (sp > 0) {
            sp -= 1;
            const pair = stack[sp];
            const na = self.nodes[pair.a];
            const nb = self.nodes[pair.b];

            if (pair.a == pair.b) {
                if (na.tri_idx >= 0) continue; // single leaf cannot self-collide
                const l: u32 = @intCast(na.left);
                const r: u32 = @intCast(na.right);
                if (sp + 3 <= stack.len) {
                    stack[sp] = .{ .a = l, .b = l };
                    sp += 1;
                    stack[sp] = .{ .a = r, .b = r };
                    sp += 1;
                    stack[sp] = .{ .a = l, .b = r };
                    sp += 1;
                }
                continue;
            }

            // Evaluate swept-AABB overlap directly inside auxiliary Memory64 bank $col_mem!
            if (cb_aabb_overlap(pair.a, pair.b) == 0) {
                continue;
            }

            if (na.tri_idx >= 0 and nb.tri_idx >= 0) {
                const ta: u32 = @intCast(na.tri_idx);
                const tb: u32 = @intCast(nb.tri_idx);
                if (!trianglesShareVertex(tris[ta], tris[tb])) {
                    if (out_len < pairs_out.len) {
                        pairs_out[out_len] = .{ .a = ta, .b = tb };
                        out_len += 1;
                    }
                }
            } else if (na.tri_idx >= 0) {
                // Descend B
                if (sp + 2 <= stack.len) {
                    stack[sp] = .{ .a = pair.a, .b = @intCast(nb.left) };
                    sp += 1;
                    stack[sp] = .{ .a = pair.a, .b = @intCast(nb.right) };
                    sp += 1;
                }
            } else if (nb.tri_idx >= 0) {
                // Descend A
                if (sp + 2 <= stack.len) {
                    stack[sp] = .{ .a = @intCast(na.left), .b = pair.b };
                    sp += 1;
                    stack[sp] = .{ .a = @intCast(na.right), .b = pair.b };
                    sp += 1;
                }
            } else {
                // Descend the larger subtree to keep traversal stack shallow
                if (na.count >= nb.count) {
                    if (sp + 2 <= stack.len) {
                        stack[sp] = .{ .a = @intCast(na.left), .b = pair.b };
                        sp += 1;
                        stack[sp] = .{ .a = @intCast(na.right), .b = pair.b };
                        sp += 1;
                    }
                } else {
                    if (sp + 2 <= stack.len) {
                        stack[sp] = .{ .a = pair.a, .b = @intCast(nb.left) };
                        sp += 1;
                        stack[sp] = .{ .a = pair.a, .b = @intCast(nb.right) };
                        sp += 1;
                    }
                }
            }
        }

        return out_len;
    }
};

inline fn trianglesShareVertex(a: [3]u32, b: [3]u32) bool {
    return a[0] == b[0] or a[0] == b[1] or a[0] == b[2] or
        a[1] == b[0] or a[1] == b[1] or a[1] == b[2] or
        a[2] == b[0] or a[2] == b[1] or a[2] == b[2];
}
