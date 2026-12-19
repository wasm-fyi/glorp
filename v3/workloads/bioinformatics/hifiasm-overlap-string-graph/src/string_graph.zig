//! Bidirected overlap string graph stored in flat memory64 CSR adjacency arenas.
//! Every non-contained read r defines two complementary vertices:
//!   2*r     = forward (+) orientation of read r
//!   2*r + 1 = reverse-complement (-) orientation of read r
//! Every directed edge u -> v has an exact skew-symmetric twin edge (v^1) -> (u^1).

const std = @import("std");
const hifi = @import("hifi_reads.zig");
const ovl = @import("overlap.zig");

pub const Edge = struct {
    to: u32,
    ovl_len: u16,
    hang_len: u16, // Myers overhang length = len(to) - ovl_len
    mismatches: u16,
    removed: bool,
    phred_llr: f32,
};

pub const StringGraph = struct {
    num_vertices: u32,
    adj_off: []u32, // CSR offset per vertex (len = num_vertices + 1)
    edges: []Edge, // flat edge array, sorted ascending by hang_len within each vertex!
    active_vertex: []bool,
    vertex_read_len: []u16,
    initial_edge_count: u32,

    pub inline fn twin(v: u32) u32 {
        return v ^ 1;
    }

    pub inline fn readId(v: u32) u32 {
        return v >> 1;
    }

    pub inline fn isRev(v: u32) bool {
        return (v & 1) == 1;
    }

    pub inline fn outSlice(self: *const StringGraph, u: u32) []const Edge {
        return self.edges[self.adj_off[u]..self.adj_off[u + 1]];
    }

    pub inline fn outSliceMut(self: *StringGraph, u: u32) []Edge {
        return self.edges[self.adj_off[u]..self.adj_off[u + 1]];
    }

    pub fn outDegree(self: *const StringGraph, u: u32) u32 {
        var deg: u32 = 0;
        for (self.outSlice(u)) |e| {
            if (!e.removed) deg += 1;
        }
        return deg;
    }

    /// By skew-symmetry of the bidirected string graph, in-degree(u) == out-degree(twin(u))!
    pub fn inDegree(self: *const StringGraph, u: u32) u32 {
        return self.outDegree(twin(u));
    }

    /// Remove directed edge u -> v AND its skew-symmetric twin (v^1) -> (u^1).
    pub fn removeEdgeSymmetric(self: *StringGraph, u: u32, v: u32) bool {
        var removed_any = false;
        for (self.outSliceMut(u)) |*e| {
            if (e.to == v and !e.removed) {
                e.removed = true;
                removed_any = true;
            }
        }
        const tv = twin(v);
        const tu = twin(u);
        for (self.outSliceMut(tv)) |*e| {
            if (e.to == tu and !e.removed) {
                e.removed = true;
            }
        }
        return removed_any;
    }

    pub fn countActiveEdges(self: *const StringGraph) u32 {
        var cnt: u32 = 0;
        for (self.edges) |e| {
            if (!e.removed) cnt += 1;
        }
        return cnt;
    }
};

const PendingEdge = struct {
    from: u32,
    to: u32,
    ovl_len: u16,
    hang_len: u16,
    mismatches: u16,
    phred_llr: f32,
};

fn pendingLessThan(_: void, a: PendingEdge, b: PendingEdge) bool {
    if (a.from != b.from) return a.from < b.from;
    if (a.hang_len != b.hang_len) return a.hang_len < b.hang_len;
    if (a.to != b.to) return a.to < b.to;
    return a.mismatches < b.mismatches;
}

pub fn buildStringGraph(
    alloc: std.mem.Allocator,
    rs: *const hifi.ReadSet,
    ovl_res: *const ovl.OverlapResult,
) !StringGraph {
    const n_reads = rs.reads.len;
    const num_vertices: u32 = @intCast(n_reads * 2);

    var active_vertex = try alloc.alloc(bool, num_vertices);
    var vertex_read_len = try alloc.alloc(u16, num_vertices);
    for (0..n_reads) |r| {
        const act = !ovl_res.is_contained[r];
        active_vertex[2 * r] = act;
        active_vertex[2 * r + 1] = act;
        vertex_read_len[2 * r] = rs.reads[r].len;
        vertex_read_len[2 * r + 1] = rs.reads[r].len;
    }

    // Collect directed edges + exact skew-symmetric twins for non-contained reads
    var pending = std.ArrayList(PendingEdge).empty;
    try pending.ensureTotalCapacity(alloc, ovl_res.overlaps.len * 2);

    for (ovl_res.overlaps) |o| {
        if (ovl_res.is_contained[o.u_read] or ovl_res.is_contained[o.v_read]) continue;
        const u: u32 = (@as(u32, o.u_read) << 1) | @as(u32, @intFromBool(o.u_rev));
        const v: u32 = (@as(u32, o.v_read) << 1) | @as(u32, @intFromBool(o.v_rev));
        if (u == v or u == StringGraph.twin(v)) continue;

        // Forward directed overlap u -> v with overhang hang_v
        try pending.append(alloc, .{
            .from = u,
            .to = v,
            .ovl_len = o.ovl_len,
            .hang_len = o.hang_v,
            .mismatches = o.mismatches,
            .phred_llr = o.phred_llr,
        });
        // Skew-symmetric twin edge (v^1) -> (u^1) with overhang hang_u
        try pending.append(alloc, .{
            .from = StringGraph.twin(v),
            .to = StringGraph.twin(u),
            .ovl_len = o.ovl_len,
            .hang_len = o.hang_u,
            .mismatches = o.mismatches,
            .phred_llr = o.phred_llr,
        });
    }

    // Sort by (from, hang_len, to) so each vertex's adjacency list is in ascending Myers order
    std.sort.pdq(PendingEdge, pending.items, {}, pendingLessThan);

    // Deduplicate parallel edges between the same (from, to) pair, keeping shortest hang
    var adj_off = try alloc.alloc(u32, num_vertices + 1);
    @memset(adj_off, 0);

    var dedup = std.ArrayList(PendingEdge).empty;
    try dedup.ensureTotalCapacity(alloc, pending.items.len);

    for (pending.items) |pe| {
        var dup = false;
        // Scan backward within same `from` vertex
        var k = dedup.items.len;
        while (k > 0 and dedup.items[k - 1].from == pe.from) {
            k -= 1;
            if (dedup.items[k].to == pe.to) {
                dup = true;
                break;
            }
        }
        if (!dup) {
            try dedup.append(alloc, pe);
            adj_off[pe.from + 1] += 1;
        }
    }

    // Prefix sum CSR offsets
    for (0..num_vertices) |v| {
        adj_off[v + 1] += adj_off[v];
    }

    var edges = try alloc.alloc(Edge, dedup.items.len);
    for (dedup.items, 0..) |pe, idx| {
        edges[idx] = .{
            .to = pe.to,
            .ovl_len = pe.ovl_len,
            .hang_len = pe.hang_len,
            .mismatches = pe.mismatches,
            .removed = false,
            .phred_llr = pe.phred_llr,
        };
    }

    return .{
        .num_vertices = num_vertices,
        .adj_off = adj_off,
        .edges = edges,
        .active_vertex = active_vertex,
        .vertex_read_len = vertex_read_len,
        .initial_edge_count = @intCast(edges.len),
    };
}
