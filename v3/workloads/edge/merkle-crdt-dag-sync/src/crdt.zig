const std = @import("std");
const dag = @import("dag.zig");

const Cid = dag.Cid;

const KvEntry = struct {
    key_id: u32,
    value: i64,
    tombstone: bool,
    lamport: u64,
    replica_id: u16,
    cid: Cid,
};

const SetEntry = struct {
    key_id: u32,
    present: bool,
    lamport: u64,
    replica_id: u16,
    cid: Cid,
};

const CounterSlot = struct {
    key_id: u32,
    pos: u64,
    neg: u64,
};

fn winsLww(
    new_lamport: u64,
    new_replica: u16,
    new_cid: Cid,
    cur_lamport: u64,
    cur_replica: u16,
    cur_cid: Cid,
) bool {
    if (new_lamport != cur_lamport) return new_lamport > cur_lamport;
    if (new_replica != cur_replica) return new_replica > cur_replica;
    return dag.cidLess(cur_cid, new_cid);
}

pub const CrdtState = struct {
    alloc: std.mem.Allocator,
    kv: std.ArrayList(KvEntry),
    set_elems: std.ArrayList(SetEntry),
    counters: std.ArrayList(CounterSlot),
    applied_cids: std.ArrayList(Cid),

    pub fn init(alloc: std.mem.Allocator) CrdtState {
        return .{
            .alloc = alloc,
            .kv = std.ArrayList(KvEntry).empty,
            .set_elems = std.ArrayList(SetEntry).empty,
            .counters = std.ArrayList(CounterSlot).empty,
            .applied_cids = std.ArrayList(Cid).empty,
        };
    }

    fn alreadyApplied(self: *const CrdtState, cid: Cid) bool {
        for (self.applied_cids.items) |c| {
            if (dag.cidEqual(c, cid)) return true;
        }
        return false;
    }

    pub fn applyNode(self: *CrdtState, node: *const dag.DagNode) !void {
        if (self.alreadyApplied(node.cid)) return;
        try self.applied_cids.append(self.alloc, node.cid);

        switch (node.op_kind) {
            .kv_put, .kv_del => {
                const is_del = (node.op_kind == .kv_del);
                for (self.kv.items) |*ent| {
                    if (ent.key_id == node.key_id) {
                        if (winsLww(node.lamport, node.replica_id, node.cid, ent.lamport, ent.replica_id, ent.cid)) {
                            ent.value = node.value;
                            ent.tombstone = is_del;
                            ent.lamport = node.lamport;
                            ent.replica_id = node.replica_id;
                            ent.cid = node.cid;
                        }
                        return;
                    }
                }
                try self.kv.append(self.alloc, .{
                    .key_id = node.key_id,
                    .value = node.value,
                    .tombstone = is_del,
                    .lamport = node.lamport,
                    .replica_id = node.replica_id,
                    .cid = node.cid,
                });
            },
            .set_add, .set_remove => {
                const is_add = (node.op_kind == .set_add);
                for (self.set_elems.items) |*ent| {
                    if (ent.key_id == node.key_id) {
                        if (winsLww(node.lamport, node.replica_id, node.cid, ent.lamport, ent.replica_id, ent.cid)) {
                            ent.present = is_add;
                            ent.lamport = node.lamport;
                            ent.replica_id = node.replica_id;
                            ent.cid = node.cid;
                        }
                        return;
                    }
                }
                try self.set_elems.append(self.alloc, .{
                    .key_id = node.key_id,
                    .present = is_add,
                    .lamport = node.lamport,
                    .replica_id = node.replica_id,
                    .cid = node.cid,
                });
            },
            .counter_add => {
                const delta = node.value;
                for (self.counters.items) |*slot| {
                    if (slot.key_id == node.key_id) {
                        if (delta >= 0) {
                            slot.pos += @intCast(delta);
                        } else {
                            slot.neg += @intCast(-delta);
                        }
                        return;
                    }
                }
                try self.counters.append(self.alloc, .{
                    .key_id = node.key_id,
                    .pos = if (delta >= 0) @intCast(delta) else 0,
                    .neg = if (delta < 0) @intCast(-delta) else 0,
                });
            },
            .merge_nop => {},
        }
    }

    pub fn canonicalDigest(self: *CrdtState) u64 {
        std.sort.pdq(KvEntry, self.kv.items, {}, struct {
            fn lt(_: void, a: KvEntry, b: KvEntry) bool {
                return a.key_id < b.key_id;
            }
        }.lt);
        std.sort.pdq(SetEntry, self.set_elems.items, {}, struct {
            fn lt(_: void, a: SetEntry, b: SetEntry) bool {
                return a.key_id < b.key_id;
            }
        }.lt);
        std.sort.pdq(CounterSlot, self.counters.items, {}, struct {
            fn lt(_: void, a: CounterSlot, b: CounterSlot) bool {
                return a.key_id < b.key_id;
            }
        }.lt);

        var hasher = std.crypto.hash.Blake3.init(.{});
        for (self.kv.items) |ent| {
            var buf: [25]u8 = undefined;
            std.mem.writeInt(u32, buf[0..4], ent.key_id, .little);
            std.mem.writeInt(i64, buf[4..12], ent.value, .little);
            std.mem.writeInt(u64, buf[12..20], ent.lamport, .little);
            std.mem.writeInt(u16, buf[20..22], ent.replica_id, .little);
            buf[22] = if (ent.tombstone) 1 else 0;
            buf[23] = 0;
            buf[24] = 0;
            hasher.update(&buf);
        }
        for (self.set_elems.items) |ent| {
            var buf: [16]u8 = undefined;
            std.mem.writeInt(u32, buf[0..4], ent.key_id, .little);
            std.mem.writeInt(u64, buf[4..12], ent.lamport, .little);
            std.mem.writeInt(u16, buf[12..14], ent.replica_id, .little);
            buf[14] = if (ent.present) 1 else 0;
            buf[15] = 0;
            hasher.update(&buf);
        }
        for (self.counters.items) |c| {
            var buf: [20]u8 = undefined;
            std.mem.writeInt(u32, buf[0..4], c.key_id, .little);
            std.mem.writeInt(u64, buf[4..12], c.pos, .little);
            std.mem.writeInt(u64, buf[12..20], c.neg, .little);
            hasher.update(&buf);
        }
        var out: [32]u8 = undefined;
        hasher.final(&out);
        return std.mem.readInt(u64, out[0..8], .little);
    }
};
