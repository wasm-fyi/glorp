const std = @import("std");
const dag = @import("dag.zig");
const crdt = @import("crdt.zig");

const Cid = dag.Cid;

pub const Replica = struct {
    id: u16,
    store: dag.BlockStore,
    state: crdt.CrdtState,
    seq: u32,

    pub fn init(alloc: std.mem.Allocator, id: u16) !Replica {
        return .{
            .id = id,
            .store = try dag.BlockStore.init(alloc, 11), // 2048 slots
            .state = crdt.CrdtState.init(alloc),
            .seq = 0,
        };
    }

    pub fn appendLocalOp(
        self: *Replica,
        op_kind: dag.OpKind,
        key_id: u32,
        value: i64,
    ) !Cid {
        var parents: [dag.MAX_PARENTS]Cid = undefined;
        const pcount: usize = @min(self.store.heads.items.len, dag.MAX_PARENTS);
        for (0..pcount) |i| {
            parents[i] = self.store.nodes.items[self.store.heads.items[i]].cid;
        }
        std.sort.pdq(Cid, parents[0..pcount], {}, struct {
            fn lt(_: void, a: Cid, b: Cid) bool {
                return dag.cidLess(a, b);
            }
        }.lt);

        self.seq += 1;
        const lamport = self.store.maxLamport() + 1;
        const cid = dag.computeCid(
            parents[0..pcount],
            self.id,
            op_kind,
            lamport,
            key_id,
            value,
            self.seq,
        );
        var full_parents = std.mem.zeroes([dag.MAX_PARENTS]Cid);
        @memcpy(full_parents[0..pcount], parents[0..pcount]);

        const node = dag.DagNode{
            .cid = cid,
            .parents = full_parents,
            .parent_count = @intCast(pcount),
            .replica_id = self.id,
            .op_kind = op_kind,
            .lamport = lamport,
            .key_id = key_id,
            .value = value,
            .seq = self.seq,
        };
        _ = try self.store.put(node);
        try self.state.applyNode(&node);
        return cid;
    }
};

pub const SyncStats = struct {
    blocks_exchanged: u64,
    causal_merges: u64,
};

// Exchange missing Merkle-DAG blocks from `src` starting at `src.store.heads` into `dst`,
// then replay them in topological causal order using a causal frontier queue.
pub fn syncReplicas(
    alloc: std.mem.Allocator,
    dst: *Replica,
    src: *const Replica,
    stats: *SyncStats,
) !void {
    const src_heads = try src.store.headCids(alloc);
    defer alloc.free(src_heads);

    // 1. BFS traversal from remote heads to discover missing DAG subgraph
    var queue = std.ArrayList(Cid).empty;
    defer queue.deinit(alloc);
    var delta = std.ArrayList(dag.DagNode).empty;
    defer delta.deinit(alloc);
    var visited = std.ArrayList(Cid).empty;
    defer visited.deinit(alloc);

    for (src_heads) |hcid| {
        if (!dst.store.contains(hcid)) {
            try queue.append(alloc, hcid);
        }
    }

    var qhead: usize = 0;
    while (qhead < queue.items.len) : (qhead += 1) {
        const cur_cid = queue.items[qhead];
        if (dst.store.contains(cur_cid)) continue;

        var seen = false;
        for (visited.items) |v| {
            if (dag.cidEqual(v, cur_cid)) {
                seen = true;
                break;
            }
        }
        if (seen) continue;
        try visited.append(alloc, cur_cid);

        const sidx = src.store.find(cur_cid) orelse return error.MissingRemoteBlock;
        const node = src.store.nodes.items[sidx];
        if (!dag.BlockStore.verifyNodeCid(&node)) return error.CorruptRemoteBlock;
        try delta.append(alloc, node);

        for (node.parents[0..node.parent_count]) |pcid| {
            if (!dst.store.contains(pcid)) {
                try queue.append(alloc, pcid);
            }
        }
    }

    if (delta.items.len == 0) return;

    // 2. Topological causal sort over `delta` (parents applied before children, tie-broken by Lamport/CID)
    const n = delta.items.len;
    const applied = try alloc.alloc(bool, n);
    defer alloc.free(applied);
    @memset(applied, false);

    // Sort candidate nodes by (lamport, replica_id, cid) so causal frontier picks deterministic order
    std.sort.pdq(dag.DagNode, delta.items, {}, struct {
        fn lt(_: void, a: dag.DagNode, b: dag.DagNode) bool {
            if (a.lamport != b.lamport) return a.lamport < b.lamport;
            if (a.replica_id != b.replica_id) return a.replica_id < b.replica_id;
            return dag.cidLess(a.cid, b.cid);
        }
    }.lt);

    var remaining = n;
    while (remaining > 0) {
        var progressed = false;
        for (delta.items, 0..) |node, i| {
            if (applied[i]) continue;
            var parents_ready = true;
            for (node.parents[0..node.parent_count]) |pcid| {
                if (!dst.store.contains(pcid)) {
                    parents_ready = false;
                    break;
                }
            }
            if (parents_ready) {
                _ = try dst.store.put(node);
                try dst.state.applyNode(&node);
                applied[i] = true;
                remaining -= 1;
                stats.blocks_exchanged += 1;
                progressed = true;
            }
        }
        if (!progressed) return error.DagCycleDetected;
    }

    if (dst.store.heads.items.len > 1) {
        _ = try dst.appendLocalOp(.merge_nop, 0, 0);
        stats.causal_merges += 1;
    }
}
