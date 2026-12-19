const std = @import("std");
const types = @import("types.zig");

const Particle = types.Particle;
const Cell = types.Cell;
const InteractionPair = types.InteractionPair;

pub const LEAF_CAPACITY: u32 = 32;
pub const MAX_LEVEL: u8 = 9;

fn expandBits3D(v_in: u32) u32 {
    var v: u32 = v_in & 0x3ff; // 10 bits -> 30-bit Morton code
    v = (v | (v << 16)) & 0x030000ff;
    v = (v | (v << 8)) & 0x0300f00f;
    v = (v | (v << 4)) & 0x030c30c3;
    v = (v | (v << 2)) & 0x09249249;
    return v;
}

pub fn morton3D(x: f64, y: f64, z: f64, min_x: f64, min_y: f64, min_z: f64, inv_span: f64) u32 {
    const nx = std.math.clamp((x - min_x) * inv_span, 0.0, 0.999999);
    const ny = std.math.clamp((y - min_y) * inv_span, 0.0, 0.999999);
    const nz = std.math.clamp((z - min_z) * inv_span, 0.0, 0.999999);
    const ix: u32 = @intFromFloat(nx * 1024.0);
    const iy: u32 = @intFromFloat(ny * 1024.0);
    const iz: u32 = @intFromFloat(nz * 1024.0);
    return (expandBits3D(ix) << 2) | (expandBits3D(iy) << 1) | expandBits3D(iz);
}

fn particleMortonLess(_: void, a: Particle, b: Particle) bool {
    if (a.morton != b.morton) return a.morton < b.morton;
    return a.orig_id < b.orig_id;
}

pub const Octree = struct {
    cells: []Cell,
    num_cells: u32,
    m2l_pairs: []InteractionPair,
    num_m2l: usize,
    p2p_pairs: []InteractionPair,
    num_p2p: usize,

    pub fn build(self: *Octree, particles: []Particle) void {
        const n = particles.len;
        if (n == 0) {
            self.num_cells = 0;
            return;
        }

        // 1. Compute cubic bounding box
        var min_x = particles[0].x;
        var max_x = particles[0].x;
        var min_y = particles[0].y;
        var max_y = particles[0].y;
        var min_z = particles[0].z;
        var max_z = particles[0].z;

        for (particles[1..]) |p| {
            if (p.x < min_x) min_x = p.x;
            if (p.x > max_x) max_x = p.x;
            if (p.y < min_y) min_y = p.y;
            if (p.y > max_y) max_y = p.y;
            if (p.z < min_z) min_z = p.z;
            if (p.z > max_z) max_z = p.z;
        }

        const span = @max(@max(max_x - min_x, max_y - min_y), max_z - min_z) * 1.0002 + 1e-6;
        const cx = 0.5 * (min_x + max_x);
        const cy = 0.5 * (min_y + max_y);
        const cz = 0.5 * (min_z + max_z);
        const half = 0.5 * span;
        const inv_span = 1.0 / span;

        // 2. Assign 30-bit Z-order Morton codes and sort via Zig std.sort.pdq
        for (particles) |*p| {
            p.morton = morton3D(p.x, p.y, p.z, cx - half, cy - half, cz - half, inv_span);
        }
        std.sort.pdq(Particle, particles, {}, particleMortonLess);

        // 3. Build adaptive octree in breadth-first order (guarantees children are contiguous & parent < child)
        self.cells[0] = .{
            .cx = cx,
            .cy = cy,
            .cz = cz,
            .radius = half * @sqrt(3.0),
            .start = 0,
            .count = @intCast(n),
            .first_child = 0,
            .num_children = 0,
            .level = 0,
        };
        self.num_cells = 1;

        var head: u32 = 0;
        while (head < self.num_cells) : (head += 1) {
            const cell = self.cells[head];
            if (cell.count <= LEAF_CAPACITY or cell.level >= MAX_LEVEL) continue;
            if (self.num_cells + 8 > self.cells.len) break;

            const shift: u5 = @intCast(27 - 3 * @as(u32, cell.level));
            const child_half = (cell.radius / @sqrt(3.0)) * 0.5;
            const child_rad = child_half * @sqrt(3.0);

            // Partition Morton-sorted particle slice by 3-bit octant at this level
            var starts: [8]u32 = undefined;
            var counts: [8]u32 = @splat(0);
            var oct_mask: [8]bool = @splat(false);

            var idx: u32 = cell.start;
            const end: u32 = cell.start + cell.count;
            while (idx < end) {
                const oct: usize = @intCast((particles[idx].morton >> shift) & 7);
                const run_start = idx;
                idx += 1;
                while (idx < end and ((particles[idx].morton >> shift) & 7) == oct) : (idx += 1) {}
                if (!oct_mask[oct]) {
                    oct_mask[oct] = true;
                    starts[oct] = run_start;
                }
                counts[oct] += idx - run_start;
            }

            const first_child = self.num_cells;
            var num_children: u8 = 0;
            for (0..8) |oct| {
                if (counts[oct] == 0) continue;
                const ox: f64 = if ((oct & 4) != 0) child_half else -child_half;
                const oy: f64 = if ((oct & 2) != 0) child_half else -child_half;
                const oz: f64 = if ((oct & 1) != 0) child_half else -child_half;
                self.cells[self.num_cells] = .{
                    .cx = cell.cx + ox,
                    .cy = cell.cy + oy,
                    .cz = cell.cz + oz,
                    .radius = child_rad,
                    .start = starts[oct],
                    .count = counts[oct],
                    .first_child = 0,
                    .num_children = 0,
                    .level = cell.level + 1,
                };
                self.num_cells += 1;
                num_children += 1;
            }
            self.cells[head].first_child = first_child;
            self.cells[head].num_children = num_children;
        }
    }

    /// Dual-tree traversal (Dehnen 2000) generating M2L (well-separated) and P2P (near-field) pairs.
    pub fn buildInteractionLists(self: *Octree, theta: f64) void {
        self.num_m2l = 0;
        self.num_p2p = 0;
        if (self.num_cells == 0) return;

        var stack: [4096]InteractionPair = undefined;
        var sp: usize = 0;
        stack[sp] = .{ .target = 0, .source = 0 };
        sp += 1;

        while (sp > 0) {
            sp -= 1;
            const pair = stack[sp];
            const ca = self.cells[pair.target];
            const cb = self.cells[pair.source];

            const dx = ca.cx - cb.cx;
            const dy = ca.cy - cb.cy;
            const dz = ca.cz - cb.cz;
            const dist2 = dx * dx + dy * dy + dz * dz;
            const rsum = ca.radius + cb.radius;

            // Multipole Acceptance Criterion (MAC): (r_a + r_b) < theta * dist
            if (pair.target != pair.source and rsum * rsum < (theta * theta) * dist2) {
                if (self.num_m2l < self.m2l_pairs.len) {
                    self.m2l_pairs[self.num_m2l] = pair;
                    self.num_m2l += 1;
                }
                continue;
            }

            const a_leaf = ca.num_children == 0;
            const b_leaf = cb.num_children == 0;

            if (a_leaf and b_leaf) {
                if (self.num_p2p < self.p2p_pairs.len) {
                    self.p2p_pairs[self.num_p2p] = pair;
                    self.num_p2p += 1;
                }
                continue;
            }

            // Split the larger (or non-leaf) cell
            if (!a_leaf and (b_leaf or ca.radius >= cb.radius)) {
                var i: u32 = 0;
                while (i < ca.num_children) : (i += 1) {
                    if (sp < stack.len) {
                        stack[sp] = .{ .target = ca.first_child + i, .source = pair.source };
                        sp += 1;
                    }
                }
            } else {
                var j: u32 = 0;
                while (j < cb.num_children) : (j += 1) {
                    if (sp < stack.len) {
                        stack[sp] = .{ .target = pair.target, .source = cb.first_child + j };
                        sp += 1;
                    }
                }
            }
        }
    }
};
