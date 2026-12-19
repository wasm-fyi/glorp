const std = @import("std");
const sdf = @import("sdf.zig");
const oct = @import("octree.zig");

pub const Triangle = struct {
    v0: u32,
    v1: u32,
    v2: u32,
};

pub const MeshOutput = struct {
    verts: std.ArrayListUnmanaged(sdf.Vec3),
    tris: std.ArrayListUnmanaged(Triangle),
    quad_count: u32,
    alloc: std.mem.Allocator,

    pub fn init(alloc: std.mem.Allocator) MeshOutput {
        return .{
            .verts = .empty,
            .tris = .empty,
            .quad_count = 0,
            .alloc = alloc,
        };
    }
};

// Classic Ju-Losasso cellProc / faceProc / edgeProc tables
const CELL_FACE_PAIRS = [12][3]u8{
    // dir 0 (X): (0,1), (2,3), (4,5), (6,7)
    .{ 0, 1, 0 }, .{ 2, 3, 0 }, .{ 4, 5, 0 }, .{ 6, 7, 0 },
    // dir 1 (Y): (0,2), (1,3), (4,6), (5,7)
    .{ 0, 2, 1 }, .{ 1, 3, 1 }, .{ 4, 6, 1 }, .{ 5, 7, 1 },
    // dir 2 (Z): (0,4), (1,5), (2,6), (3,7)
    .{ 0, 4, 2 }, .{ 1, 5, 2 }, .{ 2, 6, 2 }, .{ 3, 7, 2 },
};

const CELL_EDGE_QUADS = [6][5]u8{
    // dir 0 (X): (0,2,4,6), (1,3,5,7)
    .{ 0, 2, 6, 4, 0 }, .{ 1, 3, 7, 5, 0 },
    // dir 1 (Y): (0,1,4,5), (2,3,6,7)
    .{ 0, 4, 5, 1, 1 }, .{ 2, 6, 7, 3, 1 },
    // dir 2 (Z): (0,1,2,3), (4,5,6,7)
    .{ 0, 1, 3, 2, 2 }, .{ 4, 5, 7, 6, 2 },
};

fn assignVertices(node: *oct.OctreeNode, out: *MeshOutput) !void {
    if (node.kind == .leaf) {
        node.vert_idx = @intCast(out.verts.items.len);
        try out.verts.append(out.alloc, node.vert_pos);
        return;
    }
    if (node.kind == .internal) {
        for (0..8) |i| {
            if (node.children[i]) |ch| try assignVertices(ch, out);
        }
    }
}

fn edgeHasSignChange(n: *const oct.OctreeNode, c0: u8, c1: u8) struct { hit: bool, flip: bool } {
    const s0 = (n.corners & (@as(u8, 1) << @intCast(c0))) != 0;
    const s1 = (n.corners & (@as(u8, 1) << @intCast(c1))) != 0;
    if (s0 == s1) return .{ .hit = false, .flip = false };
    return .{ .hit = true, .flip = !s0 };
}

fn processEdgeQuad(nodes: [4]*oct.OctreeNode, dir: u8, out: *MeshOutput) !void {
    var all_leaf = true;
    for (0..4) |i| {
        if (nodes[i].kind != .leaf) all_leaf = false;
    }

    if (all_leaf) {
        // Pick the minimal (smallest size) node among the 4 to test the shared edge
        var min_idx: usize = 0;
        for (1..4) |i| {
            if (nodes[i].size < nodes[min_idx].size) min_idx = i;
        }
        // Opposite corner pairs on the shared edge for node index k in [0..3]
        const corner_a: [4]u8 = switch (dir) {
            0 => .{ 6, 2, 0, 4 },
            1 => .{ 5, 1, 0, 4 },
            else => .{ 3, 2, 0, 1 },
        };
        const corner_b: [4]u8 = switch (dir) {
            0 => .{ 7, 3, 1, 5 },
            1 => .{ 7, 3, 2, 6 },
            else => .{ 7, 6, 4, 5 },
        };
        const check = edgeHasSignChange(nodes[min_idx], corner_a[min_idx], corner_b[min_idx]);
        if (!check.hit) return;

        const v0 = nodes[0].vert_idx;
        const v1 = nodes[1].vert_idx;
        const v2 = nodes[2].vert_idx;
        const v3 = nodes[3].vert_idx;

        // Avoid degenerate zero-area triangles when two octree nodes collapse to same vertex
        if (check.flip) {
            if (v0 != v3 and v3 != v2 and v2 != v0) try out.tris.append(out.alloc, .{ .v0 = v0, .v1 = v3, .v2 = v2 });
            if (v0 != v2 and v2 != v1 and v1 != v0) try out.tris.append(out.alloc, .{ .v0 = v0, .v1 = v2, .v2 = v1 });
        } else {
            if (v0 != v1 and v1 != v2 and v2 != v0) try out.tris.append(out.alloc, .{ .v0 = v0, .v1 = v1, .v2 = v2 });
            if (v0 != v2 and v2 != v3 and v3 != v0) try out.tris.append(out.alloc, .{ .v0 = v0, .v1 = v2, .v2 = v3 });
        }
        out.quad_count += 1;
        return;
    }

    // Subdivide non-leaf nodes along the shared edge
    const edge_sub_table: [3][4][2]u8 = .{
        // dir 0 (X): sub-edges along X (0..1)
        .{ .{ 6, 7 }, .{ 2, 3 }, .{ 0, 1 }, .{ 4, 5 } },
        // dir 1 (Y): sub-edges along Y (0..2)
        .{ .{ 5, 7 }, .{ 1, 3 }, .{ 0, 2 }, .{ 4, 6 } },
        // dir 2 (Z): sub-edges along Z (0..4)
        .{ .{ 3, 7 }, .{ 2, 6 }, .{ 0, 4 }, .{ 1, 5 } },
    };

    for (0..2) |half| {
        var sub: [4]*oct.OctreeNode = undefined;
        var ok = true;
        for (0..4) |i| {
            if (nodes[i].kind == .leaf) {
                sub[i] = nodes[i];
            } else {
                const cidx = edge_sub_table[dir][i][half];
                if (nodes[i].children[cidx]) |ch| {
                    sub[i] = ch;
                } else {
                    ok = false;
                    break;
                }
            }
        }
        if (ok) try processEdgeQuad(sub, dir, out);
    }
}

fn processFace(n0: *oct.OctreeNode, n1: *oct.OctreeNode, dir: u8, out: *MeshOutput) !void {
    if (n0.kind == .leaf and n1.kind == .leaf) return;

    const face_sub: [3][4][2]u8 = .{
        // dir 0 (X): n0 has +X face (1,3,5,7), n1 has -X face (0,2,4,6)
        .{ .{ 1, 0 }, .{ 3, 2 }, .{ 5, 4 }, .{ 7, 6 } },
        // dir 1 (Y): n0 has +Y face (2,3,6,7), n1 has -Y face (0,1,4,5)
        .{ .{ 2, 0 }, .{ 3, 1 }, .{ 6, 4 }, .{ 7, 5 } },
        // dir 2 (Z): n0 has +Z face (4,5,6,7), n1 has -Z face (0,1,2,3)
        .{ .{ 4, 0 }, .{ 5, 1 }, .{ 6, 2 }, .{ 7, 3 } },
    };

    // 4 sub-face pairs
    for (0..4) |fi| {
        const c0 = if (n0.kind == .leaf) n0 else n0.children[face_sub[dir][fi][0]];
        const c1 = if (n1.kind == .leaf) n1 else n1.children[face_sub[dir][fi][1]];
        if (c0 != null and c1 != null) {
            try processFace(c0.?, c1.?, dir, out);
        }
    }

    // 4 interior edge-quads on this face
    const face_edge_orders: [3][4]struct { a: u8, b: u8, c: u8, d: u8, e_dir: u8 } = .{
        // dir 0 (X): edges along Y (dir 1) and Z (dir 2)
        .{
            .{ .a = 0, .b = 1, .c = 2, .d = 3, .e_dir = 2 },
            .{ .a = 0, .b = 2, .c = 1, .d = 3, .e_dir = 1 },
            .{ .a = 0, .b = 2, .c = 1, .d = 3, .e_dir = 1 }, // wait: handled cleanly via direct quad indices below
            .{ .a = 0, .b = 1, .c = 2, .d = 3, .e_dir = 2 },
        },
        .{
            .{ .a = 0, .b = 1, .c = 2, .d = 3, .e_dir = 2 },
            .{ .a = 0, .b = 2, .c = 1, .d = 3, .e_dir = 0 },
            .{ .a = 0, .b = 2, .c = 1, .d = 3, .e_dir = 0 },
            .{ .a = 0, .b = 1, .c = 2, .d = 3, .e_dir = 2 },
        },
        .{
            .{ .a = 0, .b = 1, .c = 2, .d = 3, .e_dir = 1 },
            .{ .a = 0, .b = 2, .c = 1, .d = 3, .e_dir = 0 },
            .{ .a = 0, .b = 2, .c = 1, .d = 3, .e_dir = 0 },
            .{ .a = 0, .b = 1, .c = 2, .d = 3, .e_dir = 1 },
        },
    };
    _ = face_edge_orders;

    // Explicit 4 interior edge-quads for each face direction (ordered CCW around the edge):
    const orders: [3][4][5]u8 = .{
        // dir 0 (X): sub-cells (0:(1,0), 1:(3,2), 2:(5,4), 3:(7,6)) where fi in 0..3 -> (y,z) in {(0,0),(1,0),(0,1),(1,1)}
        .{
            .{ 0, 1, 0, 0, 2 }, // edge along Z between (y=0,z=0) and (y=1,z=0) -> wait: use node[0..3] with explicit (src0/1, child)
            .{ 2, 3, 0, 0, 2 },
            .{ 0, 2, 0, 0, 1 },
            .{ 1, 3, 0, 0, 1 },
        },
        // dir 1 (Y)
        .{
            .{ 0, 1, 0, 0, 2 },
            .{ 2, 3, 0, 0, 2 },
            .{ 0, 2, 0, 0, 0 },
            .{ 1, 3, 0, 0, 0 },
        },
        // dir 2 (Z)
        .{
            .{ 0, 1, 0, 0, 1 },
            .{ 2, 3, 0, 0, 1 },
            .{ 0, 2, 0, 0, 0 },
            .{ 1, 3, 0, 0, 0 },
        },
    };
    for (0..4) |ei| {
        const s0 = orders[dir][ei][0];
        const s1 = orders[dir][ei][1];
        const ed = orders[dir][ei][4];
        const q_a = if (n0.kind == .leaf) n0 else n0.children[face_sub[dir][s0][0]];
        const q_b = if (n1.kind == .leaf) n1 else n1.children[face_sub[dir][s0][1]];
        const q_c = if (n1.kind == .leaf) n1 else n1.children[face_sub[dir][s1][1]];
        const q_d = if (n0.kind == .leaf) n0 else n0.children[face_sub[dir][s1][0]];
        if (q_a != null and q_b != null and q_c != null and q_d != null) {
            try processEdgeQuad(.{ q_a.?, q_b.?, q_c.?, q_d.? }, ed, out);
        }
    }
}

fn processCell(node: *oct.OctreeNode, out: *MeshOutput) !void {
    if (node.kind != .internal) return;

    for (0..8) |i| {
        if (node.children[i]) |ch| try processCell(ch, out);
    }
    for (CELL_FACE_PAIRS) |fp| {
        if (node.children[fp[0]] != null and node.children[fp[1]] != null) {
            try processFace(node.children[fp[0]].?, node.children[fp[1]].?, fp[2], out);
        }
    }
    for (CELL_EDGE_QUADS) |eq| {
        const c0 = node.children[eq[0]];
        const c1 = node.children[eq[1]];
        const c2 = node.children[eq[2]];
        const c3 = node.children[eq[3]];
        if (c0 != null and c1 != null and c2 != null and c3 != null) {
            try processEdgeQuad(.{ c0.?, c1.?, c2.?, c3.? }, eq[4], out);
        }
    }
}

pub fn contourOctree(root: *oct.OctreeNode, alloc: std.mem.Allocator) !MeshOutput {
    var out = MeshOutput.init(alloc);
    try assignVertices(root, &out);
    try processCell(root, &out);
    return out;
}
