const std = @import("std");
const ir = @import("ir.zig");
const domtree = @import("domtree.zig");
const gvn = @import("gvn.zig");
const corpus = @import("corpus.zig");

var g_heap_buf: [512 * 1024]u8 = undefined;
var g_func: ir.Function = undefined;
var g_dom: domtree.DomTree = undefined;
var g_gvn: gvn.GvnPass = undefined;

fn fnv64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

fn verifyDominance(func: *const ir.Function, dt: *const domtree.DomTree) bool {
    for (0..func.num_insts) |i| {
        const ins = &func.insts[i];
        if (!ins.alive) continue;
        if (ins.op == .phi) continue;
        if (ins.lhs >= 0) {
            const d = func.def_inst[@intCast(ins.lhs)];
            if (d >= 0) {
                const db = func.insts[@intCast(d)].block;
                if (!dt.dominates(db, ins.block)) return false;
            }
        }
        if (ins.rhs >= 0) {
            const d = func.def_inst[@intCast(ins.rhs)];
            if (d >= 0) {
                const db = func.insts[@intCast(d)].block;
                if (!dt.dominates(db, ins.block)) return false;
            }
        }
    }
    return true;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const alloc = fba.allocator();

    var h: u64 = 14695981039346656037;
    const stages_list = [_]usize{ 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 34, 36, 38 };

    for (stages_list, 0..) |st, k| {
        fba.reset();
        const seed: u64 = 0x517cc1b727220a95 ^ (@as(u64, k + 1) *% 0x9e3779b97f4a7c15);
        corpus.buildTestCfg(&g_func, st, seed);
        g_dom.build(&g_func);
        g_gvn.run(&g_func, &g_dom, alloc) catch return 0xDEAD_0001;

        if (!verifyDominance(&g_func, &g_dom)) return 0xDEAD_0002;
        if (g_gvn.stats.eliminated_exprs == 0) return 0xDEAD_0003;

        h = fnv64(h, g_gvn.stats.eliminated_exprs);
        h = fnv64(h, g_gvn.stats.eliminated_phis);
        h = fnv64(h, g_gvn.stats.folded_consts);
        h = fnv64(h, g_gvn.stats.simplified_identities);
        h = fnv64(h, g_gvn.stats.unique_vns);

        for (0..g_func.num_insts) |i| {
            const ins = &g_func.insts[i];
            h = fnv64(h, if (ins.alive) 1 else 0);
            h = fnv64(h, @intFromEnum(ins.op));
            if (ins.dst >= 0) {
                h = fnv64(h, g_gvn.val_vn[@intCast(ins.dst)]);
                h = fnv64(h, @bitCast(@as(i64, g_gvn.val_leader[@intCast(ins.dst)])));
            }
        }
    }

    return h;
}
