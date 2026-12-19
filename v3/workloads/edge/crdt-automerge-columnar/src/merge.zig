const std = @import("std");
const opset = @import("opset.zig");
const rle = @import("rle.zig");

const ActorId = opset.ActorId;
const ChangeHash = opset.ChangeHash;
const OpId = opset.OpId;
const Op = opset.Op;
const ColumnarDoc = opset.ColumnarDoc;

pub const SyncBloom = struct {
    bits: [256]u8 = @splat(0),

    pub fn insertHash(self: *SyncBloom, h: ChangeHash) void {
        const h1 = std.mem.readInt(u32, h[0..4], .little);
        const h2 = std.mem.readInt(u32, h[4..8], .little);
        const h3 = std.mem.readInt(u32, h[8..12], .little);
        const indices = [_]u32{ h1 % 2048, h2 % 2048, h3 % 2048 };
        for (indices) |bit| {
            self.bits[bit >> 3] |= (@as(u8, 1) << @as(u3, @truncate(bit & 7)));
        }
    }

    pub fn mightContain(self: *const SyncBloom, h: ChangeHash) bool {
        const h1 = std.mem.readInt(u32, h[0..4], .little);
        const h2 = std.mem.readInt(u32, h[4..8], .little);
        const h3 = std.mem.readInt(u32, h[8..12], .little);
        const indices = [_]u32{ h1 % 2048, h2 % 2048, h3 % 2048 };
        for (indices) |bit| {
            if ((self.bits[bit >> 3] & (@as(u8, 1) << @as(u3, @truncate(bit & 7)))) == 0) {
                return false;
            }
        }
        return true;
    }

    pub fn mergeFrom(self: *SyncBloom, other: *const SyncBloom) void {
        rle.simdBloomOr(&self.bits, &other.bits);
    }
};

fn findActorIndex(actors: []const ActorId, target: ActorId) u32 {
    var lo: usize = 0;
    var hi: usize = actors.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        switch (opset.compareActorBytes(actors[mid], target)) {
            .lt => lo = mid + 1,
            .gt => hi = mid,
            .eq => return @intCast(mid),
        }
    }
    unreachable;
}

fn remapOpId(id: OpId, remap: []const u32) OpId {
    if (id.isRoot()) return OpId.ROOT;
    return .{ .counter = id.counter, .actor = remap[id.actor] };
}

fn remapOp(alloc: std.mem.Allocator, op: Op, remap: []const u32) !Op {
    var new_preds = try alloc.alloc(OpId, op.preds.len);
    for (op.preds, 0..) |p, i| {
        new_preds[i] = remapOpId(p, remap);
    }
    // Sort preds canonically
    std.mem.sort(OpId, new_preds, {}, struct {
        fn lt(_: void, a: OpId, b: OpId) bool {
            if (a.counter != b.counter) return a.counter < b.counter;
            return a.actor < b.actor;
        }
    }.lt);

    return .{
        .obj = remapOpId(op.obj, remap),
        .key_str = op.key_str,
        .elem_id = if (op.elem_id) |eid| remapOpId(eid, remap) else null,
        .id = remapOpId(op.id, remap),
        .insert = op.insert,
        .action = op.action,
        .val = op.val,
        .preds = new_preds,
        .overwritten = false,
    };
}

/// Merge two sorted ActorTables into a deduplicated sorted union + remap tables
fn unionActorTables(
    alloc: std.mem.Allocator,
    a: []const ActorId,
    b: []const ActorId,
) !struct { merged: []ActorId, remap_a: []u32, remap_b: []u32 } {
    var merged = std.ArrayList(ActorId).empty;
    var i: usize = 0;
    var j: usize = 0;
    while (i < a.len and j < b.len) {
        switch (opset.compareActorBytes(a[i], b[j])) {
            .lt => {
                try merged.append(alloc, a[i]);
                i += 1;
            },
            .gt => {
                try merged.append(alloc, b[j]);
                j += 1;
            },
            .eq => {
                try merged.append(alloc, a[i]);
                i += 1;
                j += 1;
            },
        }
    }
    while (i < a.len) : (i += 1) try merged.append(alloc, a[i]);
    while (j < b.len) : (j += 1) try merged.append(alloc, b[j]);

    const merged_slice = try merged.toOwnedSlice(alloc);
    var remap_a = try alloc.alloc(u32, a.len);
    for (a, 0..) |act, idx| remap_a[idx] = findActorIndex(merged_slice, act);
    var remap_b = try alloc.alloc(u32, b.len);
    for (b, 0..) |act, idx| remap_b[idx] = findActorIndex(merged_slice, act);

    return .{ .merged = merged_slice, .remap_a = remap_a, .remap_b = remap_b };
}

/// Compute a deterministic BLAKE3 head hash for an op set
pub fn computeOpSetHash(doc: *const ColumnarDoc) ChangeHash {
    var hasher = std.crypto.hash.Blake3.init(.{});
    for (doc.actors) |a| hasher.update(&a);
    for (doc.ops) |op| {
        var hdr: [4]u64 = .{
            op.obj.counter,
            op.obj.actor,
            op.id.counter,
            op.id.actor,
        };
        hasher.update(std.mem.sliceAsBytes(&hdr));
        if (op.key_str) |ks| hasher.update(ks);
        if (op.elem_id) |eid| {
            var e: [2]u64 = .{ eid.counter, eid.actor };
            hasher.update(std.mem.sliceAsBytes(&e));
        }
        const flags = [_]u8{ @intFromBool(op.insert), @intFromEnum(op.action) };
        hasher.update(&flags);
    }
    var out: ChangeHash = undefined;
    hasher.final(&out);
    return out;
}

/// Canonical Automerge OpSet CRDT merger:
/// 1. Actor table union + O(N) column actor remapping
/// 2. Deduplication by global OpId (counter, actor)
/// 3. Pred/Succ overwrite liveness computation (MVR conflicts + Del tombstones)
/// 4. RGA (Replicated Growable Array) topological ordering for list/text objects
///    with descending OpId tie-breaking for concurrent inserts after the same elem_id!
pub fn mergeDocuments(
    alloc: std.mem.Allocator,
    doc_a: *const ColumnarDoc,
    doc_b: *const ColumnarDoc,
) !ColumnarDoc {
    const actor_union = try unionActorTables(alloc, doc_a.actors, doc_b.actors);

    var combined = std.ArrayList(Op).empty;
    try combined.ensureTotalCapacity(alloc, doc_a.ops.len + doc_b.ops.len);
    for (doc_a.ops) |op| try combined.append(alloc, try remapOp(alloc, op, actor_union.remap_a));
    for (doc_b.ops) |op| try combined.append(alloc, try remapOp(alloc, op, actor_union.remap_b));

    // Sort by (id.counter, id.actor) to deduplicate identical ops from shared history
    std.mem.sort(Op, combined.items, {}, struct {
        fn lt(_: void, a: Op, b: Op) bool {
            if (a.id.counter != b.id.counter) return a.id.counter < b.id.counter;
            return a.id.actor < b.id.actor;
        }
    }.lt);

    var deduped = std.ArrayList(Op).empty;
    try deduped.ensureTotalCapacity(alloc, combined.items.len);
    for (combined.items) |op| {
        if (deduped.items.len > 0 and deduped.items[deduped.items.len - 1].id.eql(op.id)) {
            continue;
        }
        try deduped.append(alloc, op);
    }

    // Build OpId -> index lookup table (sorted by id, so binary search is O(log N))
    const ops_by_id = deduped.items;
    const findOp = struct {
        fn find(slice: []const Op, target: OpId) ?usize {
            var lo: usize = 0;
            var hi: usize = slice.len;
            while (lo < hi) {
                const mid = lo + (hi - lo) / 2;
                const cur = slice[mid].id;
                if (cur.counter < target.counter or (cur.counter == target.counter and cur.actor < target.actor)) {
                    lo = mid + 1;
                } else if (cur.counter == target.counter and cur.actor == target.actor) {
                    return mid;
                } else {
                    hi = mid;
                }
            }
            return null;
        }
    }.find;

    // Mark predecessor ops as overwritten when succeeded by a Set or Del (not Inc)
    for (ops_by_id) |op| {
        if (op.action == .set or op.action == .del) {
            for (op.preds) |p| {
                if (findOp(ops_by_id, p)) |pidx| {
                    ops_by_id[pidx].overwritten = true;
                }
            }
        }
    }

    // Separate map ops vs sequence (RGA list/text) ops, then arrange in canonical OpSet order
    var map_ops = std.ArrayList(Op).empty;
    var seq_ops = std.ArrayList(Op).empty;
    for (ops_by_id) |op| {
        if (op.elem_id != null) {
            try seq_ops.append(alloc, op);
        } else {
            try map_ops.append(alloc, op);
        }
    }

    // Sort map ops canonically by (obj.counter, obj.actor, key_str, id.counter, id.actor)
    std.mem.sort(Op, map_ops.items, {}, struct {
        fn lt(_: void, a: Op, b: Op) bool {
            if (a.obj.counter != b.obj.counter) return a.obj.counter < b.obj.counter;
            if (a.obj.actor != b.obj.actor) return a.obj.actor < b.obj.actor;
            const ka = a.key_str orelse "";
            const kb = b.key_str orelse "";
            const ko = std.mem.order(u8, ka, kb);
            if (ko != .eq) return ko == .lt;
            if (a.id.counter != b.id.counter) return a.id.counter < b.id.counter;
            return a.id.actor < b.id.actor;
        }
    }.lt);

    // Order sequence ops per object via RGA DFS traversal:
    // Children inserted after the same elem_id are visited in DESCENDING OpId order
    // (standard Automerge / Kleppmann RGA causal tree rule!)
    var ordered_seq = std.ArrayList(Op).empty;
    try ordered_seq.ensureTotalCapacity(alloc, seq_ops.items.len);

    // Collect distinct sequence object IDs
    var seq_objs = std.ArrayList(OpId).empty;
    for (seq_ops.items) |op| {
        var found = false;
        for (seq_objs.items) |so| {
            if (so.eql(op.obj)) {
                found = true;
                break;
            }
        }
        if (!found) try seq_objs.append(alloc, op.obj);
    }
    std.mem.sort(OpId, seq_objs.items, {}, struct {
        fn lt(_: void, a: OpId, b: OpId) bool {
            if (a.counter != b.counter) return a.counter < b.counter;
            return a.actor < b.actor;
        }
    }.lt);

    for (seq_objs.items) |obj_id| {
        var inserts = std.ArrayList(Op).empty;
        var updates = std.ArrayList(Op).empty;
        for (seq_ops.items) |op| {
            if (!op.obj.eql(obj_id)) continue;
            if (op.insert) {
                try inserts.append(alloc, op);
            } else {
                try updates.append(alloc, op);
            }
        }

        // Sort updates by (elem_id, id) so we attach them right after their target element
        std.mem.sort(Op, updates.items, {}, struct {
            fn lt(_: void, a: Op, b: Op) bool {
                const ea = a.elem_id orelse OpId.ROOT;
                const eb = b.elem_id orelse OpId.ROOT;
                if (ea.counter != eb.counter) return ea.counter < eb.counter;
                if (ea.actor != eb.actor) return ea.actor < eb.actor;
                if (a.id.counter != b.id.counter) return a.id.counter < b.id.counter;
                return a.id.actor < b.id.actor;
            }
        }.lt);

        // Iterative RGA DFS starting from OpId.ROOT (HEAD)
        var stack = std.ArrayList(OpId).empty;
        try stack.append(alloc, OpId.ROOT);

        var children = std.ArrayList(Op).empty;
        while (stack.items.len > 0) {
            const parent_id = stack.pop().?;
            if (!parent_id.isRoot()) {
                // Emit the insert op itself
                for (inserts.items) |ins| {
                    if (ins.id.eql(parent_id)) {
                        try ordered_seq.append(alloc, ins);
                        break;
                    }
                }
                // Emit any non-insert updates/deletes targeting parent_id
                for (updates.items) |upd| {
                    if (upd.elem_id) |eid| {
                        if (eid.eql(parent_id)) {
                            try ordered_seq.append(alloc, upd);
                        }
                    }
                }
            }

            // Find all inserts whose elem_id == parent_id
            children.clearRetainingCapacity();
            for (inserts.items) |ins| {
                if (ins.elem_id) |eid| {
                    if (eid.eql(parent_id)) {
                        try children.append(alloc, ins);
                    }
                }
            }
            // Sort children ASCENDING so pushing onto LIFO stack pops DESCENDING OpId first!
            std.mem.sort(Op, children.items, {}, struct {
                fn lt(_: void, a: Op, b: Op) bool {
                    if (a.id.counter != b.id.counter) return a.id.counter < b.id.counter;
                    return a.id.actor < b.id.actor;
                }
            }.lt);
            for (children.items) |ch| {
                try stack.append(alloc, ch.id);
            }
        }
    }

    // Final canonical OpSet = map_ops ++ ordered_seq
    var final_ops = std.ArrayList(Op).empty;
    try final_ops.ensureTotalCapacity(alloc, map_ops.items.len + ordered_seq.items.len);
    try final_ops.appendSlice(alloc, map_ops.items);
    try final_ops.appendSlice(alloc, ordered_seq.items);

    var heads = try alloc.alloc(ChangeHash, 1);
    var res = ColumnarDoc{
        .actors = actor_union.merged,
        .heads = heads,
        .ops = try final_ops.toOwnedSlice(alloc),
    };
    heads[0] = computeOpSetHash(&res);
    return res;
}

pub const MaterializedStats = struct {
    live_map_entries: u64,
    mvr_conflicts: u64,
    live_seq_elems: u64,
    tombstones: u64,
    counter_sum: i64,
    state_hash: u64,
};

/// Materialize final CRDT document state (MVR map keys, CRDT counter sums, RGA sequence order)
pub fn materializeState(doc: *const ColumnarDoc) MaterializedStats {
    var hasher = std.crypto.hash.Blake3.init(.{});
    var live_map: u64 = 0;
    var mvr_conflicts: u64 = 0;
    var live_seq: u64 = 0;
    var tombstones: u64 = 0;
    var counter_sum: i64 = 0;

    // Group consecutive map ops with identical (obj, key_str) to count live MVR values & counter increments
    var i: usize = 0;
    while (i < doc.ops.len) {
        const op = doc.ops[i];
        if (op.elem_id == null) {
            const key = op.key_str orelse "";
            var j = i;
            var live_in_key: u64 = 0;
            var key_counter_base: i64 = 0;
            var key_counter_inc: i64 = 0;
            var is_counter = false;
            while (j < doc.ops.len and doc.ops[j].elem_id == null and
                doc.ops[j].obj.eql(op.obj) and
                std.mem.eql(u8, doc.ops[j].key_str orelse "", key)) : (j += 1)
            {
                const cur = doc.ops[j];
                if (cur.action == .inc) {
                    is_counter = true;
                    switch (cur.val) {
                        .int_val => |d| key_counter_inc += d,
                        .counter_val => |d| key_counter_inc += d,
                        else => {},
                    }
                } else if (cur.action == .del) {
                    tombstones += 1;
                } else if (!cur.overwritten) {
                    live_in_key += 1;
                    switch (cur.val) {
                        .counter_val => |c| {
                            is_counter = true;
                            key_counter_base += c;
                        },
                        .str_val => |s| hasher.update(s),
                        .int_val => |n| {
                            var tmp: [8]u8 = undefined;
                            std.mem.writeInt(i64, &tmp, n, .little);
                            hasher.update(&tmp);
                        },
                        .uint_val => |u| {
                            var tmp: [8]u8 = undefined;
                            std.mem.writeInt(u64, &tmp, u, .little);
                            hasher.update(&tmp);
                        },
                        .bool_val => |b| hasher.update(&[_]u8{@intFromBool(b)}),
                        else => {},
                    }
                    hasher.update(key);
                }
            }
            if (is_counter) {
                const total = key_counter_base + key_counter_inc;
                counter_sum += total;
                var tmp: [8]u8 = undefined;
                std.mem.writeInt(i64, &tmp, total, .little);
                hasher.update(&tmp);
            }
            if (live_in_key > 0) {
                live_map += 1;
                if (live_in_key > 1) mvr_conflicts += (live_in_key - 1);
            }
            i = j;
        } else {
            // Sequence RGA element: insert op optionally followed by updates/deletes
            if (op.insert) {
                var deleted = op.overwritten;
                var active_val = op.val;
                var j = i + 1;
                while (j < doc.ops.len and !doc.ops[j].insert and
                    doc.ops[j].obj.eql(op.obj) and
                    doc.ops[j].elem_id != null and
                    doc.ops[j].elem_id.?.eql(op.id)) : (j += 1)
                {
                    if (doc.ops[j].action == .del) {
                        deleted = true;
                        tombstones += 1;
                    } else if (!doc.ops[j].overwritten) {
                        deleted = false;
                        active_val = doc.ops[j].val;
                    }
                }
                if (!deleted) {
                    live_seq += 1;
                    switch (active_val) {
                        .str_val => |s| hasher.update(s),
                        .int_val => |n| {
                            var tmp: [8]u8 = undefined;
                            std.mem.writeInt(i64, &tmp, n, .little);
                            hasher.update(&tmp);
                        },
                        else => {},
                    }
                }
                i = j;
            } else {
                i += 1;
            }
        }
    }

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return .{
        .live_map_entries = live_map,
        .mvr_conflicts = mvr_conflicts,
        .live_seq_elems = live_seq,
        .tombstones = tombstones,
        .counter_sum = counter_sum,
        .state_hash = std.mem.readInt(u64, digest[0..8], .little),
    };
}
