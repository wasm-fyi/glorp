const std = @import("std");
const types = @import("types.zig");

const NUM_ACCOUNTS = types.NUM_ACCOUNTS;
const MAX_EDGES = types.MAX_EDGES;
const RawTx = types.RawTx;
const CsrEdge = types.CsrEdge;

fn edgeLessByTs(_: void, a: CsrEdge, b: CsrEdge) bool {
    if (a.ts != b.ts) return a.ts < b.ts;
    if (a.neighbor != b.neighbor) return a.neighbor < b.neighbor;
    return a.tx_id < b.tx_id;
}

/// Memory64 Temporal Directed Multigraph in dual Forward + Reverse CSR layout.
/// Each vertex's adjacency slice is sorted by ascending timestamp `ts` so
/// causal temporal window queries run in O(log deg) via binary search.
pub const TemporalMultigraph = struct {
    raw: [MAX_EDGES]RawTx,
    edge_count: usize,

    fwd_offsets: [NUM_ACCOUNTS + 1]u32,
    fwd_edges: [MAX_EDGES]CsrEdge,

    rev_offsets: [NUM_ACCOUNTS + 1]u32,
    rev_edges: [MAX_EDGES]CsrEdge,

    cursor: [NUM_ACCOUNTS]u32,

    pub fn reset(self: *TemporalMultigraph) void {
        self.edge_count = 0;
        @memset(&self.fwd_offsets, 0);
        @memset(&self.rev_offsets, 0);
        @memset(&self.cursor, 0);
    }

    pub inline fn addTx(self: *TemporalMultigraph, src: u32, dst: u32, ts: u32, amount: i64, flags: u32) void {
        if (self.edge_count >= MAX_EDGES or src == dst) return;
        self.raw[self.edge_count] = .{
            .src = src,
            .dst = dst,
            .ts = ts,
            .flags = flags,
            .amount = amount,
        };
        self.edge_count += 1;
    }

    pub fn buildCsr(self: *TemporalMultigraph) void {
        const n = self.edge_count;

        @memset(&self.fwd_offsets, 0);
        @memset(&self.rev_offsets, 0);

        for (0..n) |i| {
            const tx = self.raw[i];
            self.fwd_offsets[tx.src + 1] += 1;
            self.rev_offsets[tx.dst + 1] += 1;
        }

        for (1..NUM_ACCOUNTS + 1) |v| {
            self.fwd_offsets[v] += self.fwd_offsets[v - 1];
            self.rev_offsets[v] += self.rev_offsets[v - 1];
        }

        // Fill forward CSR
        @memcpy(self.cursor[0..NUM_ACCOUNTS], self.fwd_offsets[0..NUM_ACCOUNTS]);
        for (0..n) |i| {
            const tx = self.raw[i];
            const pos = self.cursor[tx.src];
            self.cursor[tx.src] = pos + 1;
            self.fwd_edges[pos] = .{
                .neighbor = tx.dst,
                .ts = tx.ts,
                .tx_id = @intCast(i),
                .flags = tx.flags,
                .amount = tx.amount,
            };
        }

        // Fill reverse CSR
        @memcpy(self.cursor[0..NUM_ACCOUNTS], self.rev_offsets[0..NUM_ACCOUNTS]);
        for (0..n) |i| {
            const tx = self.raw[i];
            const pos = self.cursor[tx.dst];
            self.cursor[tx.dst] = pos + 1;
            self.rev_edges[pos] = .{
                .neighbor = tx.src,
                .ts = tx.ts,
                .tx_id = @intCast(i),
                .flags = tx.flags,
                .amount = tx.amount,
            };
        }

        // Sort each vertex's forward & reverse adjacency list by ascending timestamp
        for (0..NUM_ACCOUNTS) |v| {
            const fs = self.fwd_offsets[v];
            const fe = self.fwd_offsets[v + 1];
            if (fe - fs > 1) {
                std.sort.pdq(CsrEdge, self.fwd_edges[fs..fe], {}, edgeLessByTs);
            }
            const rs = self.rev_offsets[v];
            const re = self.rev_offsets[v + 1];
            if (re - rs > 1) {
                std.sort.pdq(CsrEdge, self.rev_edges[rs..re], {}, edgeLessByTs);
            }
        }
    }

    pub inline fn outSlice(self: *const TemporalMultigraph, v: u32) []const CsrEdge {
        const s = self.fwd_offsets[v];
        const e = self.fwd_offsets[v + 1];
        return self.fwd_edges[s..e];
    }

    pub inline fn inSlice(self: *const TemporalMultigraph, v: u32) []const CsrEdge {
        const s = self.rev_offsets[v];
        const e = self.rev_offsets[v + 1];
        return self.rev_edges[s..e];
    }

    /// Lower-bound index in timestamp-sorted edge slice for first edge with `ts >= target_ts`.
    pub fn lowerBoundTs(edges: []const CsrEdge, target_ts: u32) usize {
        var lo: usize = 0;
        var hi: usize = edges.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            if (edges[mid].ts < target_ts) {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        return lo;
    }
};
