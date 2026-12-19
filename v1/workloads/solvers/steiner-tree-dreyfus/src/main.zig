const std = @import("std");
const instances = @import("instances.zig");
const dw = @import("dreyfus_wagner.zig");
const verify = @import("verify_tree.zig");

var arena_buf: [16 * 1024 * 1024]u8 = undefined;

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    const suite = instances.buildSuite(alloc) catch @trap();
    var hasher = std.hash.XxHash64.init(0x9E3779B97F4A7C15);

    for (suite) |inst| {
        const res = dw.solveDreyfusWagner(alloc, inst.g, inst.terminals) catch @trap();
        const ok = verify.verifySteinerTree(alloc, inst.g, inst.terminals, res) catch @trap();
        if (!ok) @trap();

        if (inst.brute_force_check) {
            const bf = verify.bruteForceSteinerWeight(alloc, inst.g, inst.terminals) catch @trap();
            if (bf != res.opt_weight) @trap();
        }

        hasher.update(std.mem.asBytes(&res.opt_weight));
        hasher.update(std.mem.asBytes(&res.steiner_nodes));
        hasher.update(std.mem.asBytes(&res.dp_states_eval));
        const edge_cnt: u64 = res.tree_edges.len;
        hasher.update(std.mem.asBytes(&edge_cnt));
        for (res.tree_edges) |e| {
            hasher.update(std.mem.asBytes(&e.u));
            hasher.update(std.mem.asBytes(&e.v));
            hasher.update(std.mem.asBytes(&e.w));
        }
    }

    return hasher.final();
}
