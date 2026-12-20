const std = @import("std");
const cfg_mod = @import("cfg.zig");
const dup_mod = @import("tail_dup.zig");
const Cfg = cfg_mod.Cfg;

var heap_buf: [256 * 1024]u8 align(16) = undefined;

fn buildDiamondChainCfg(alloc: std.mem.Allocator) !Cfg {
    var cfg = Cfg{};
    // B0: entry, check r0 < 100 (hot true 95.0, cold false 5.0)
    const b0 = try cfg.addBlock(alloc, 100.0);
    // B1: hot branch: r2 = 10, r3 = 20
    const b1 = try cfg.addBlock(alloc, 95.0);
    // B2: cold branch: r4 = r0 + 7
    const b2 = try cfg.addBlock(alloc, 5.0);
    // B3: merge block (tail to duplicate!): r5 = phi(B1:r2, B2:r4), r6 = r5 * r3 + 3, check r1 < 50
    const b3 = try cfg.addBlock(alloc, 100.0);
    // B4: hot exit: r7 = r6 + r0
    const b4 = try cfg.addBlock(alloc, 88.0);
    // B5: cold side path: r8 = r6 - r1
    const b5 = try cfg.addBlock(alloc, 12.0);
    // B6: second merge (tail to duplicate!): r9 = phi(B4:r7, B5:r8), r10 = r9 + 11
    const b6 = try cfg.addBlock(alloc, 100.0);

    try cfg.blocks.items[b0].insts.appendSlice(alloc, &.{
        .{ .op = .Const, .dst = 11, .lhs = 0, .rhs = 0, .imm = 100, .phi_pred0 = 0, .phi_pred1 = 0 },
        .{ .op = .CmpLt, .dst = 12, .lhs = 0, .rhs = 11, .imm = 0, .phi_pred0 = 0, .phi_pred1 = 0 },
    });
    cfg.blocks.items[b0].term = .BranchIf;
    cfg.blocks.items[b0].cond_reg = 12;
    cfg.blocks.items[b0].succ_true = .{ .target = b1, .weight = 95.0 };
    cfg.blocks.items[b0].succ_false = .{ .target = b2, .weight = 5.0 };

    try cfg.blocks.items[b1].insts.appendSlice(alloc, &.{
        .{ .op = .Const, .dst = 2, .lhs = 0, .rhs = 0, .imm = 10, .phi_pred0 = 0, .phi_pred1 = 0 },
        .{ .op = .Const, .dst = 3, .lhs = 0, .rhs = 0, .imm = 20, .phi_pred0 = 0, .phi_pred1 = 0 },
    });
    cfg.blocks.items[b1].term = .Jump;
    cfg.blocks.items[b1].succ_true = .{ .target = b3, .weight = 95.0 };

    try cfg.blocks.items[b2].insts.appendSlice(alloc, &.{
        .{ .op = .Const, .dst = 13, .lhs = 0, .rhs = 0, .imm = 7, .phi_pred0 = 0, .phi_pred1 = 0 },
        .{ .op = .Add, .dst = 4, .lhs = 0, .rhs = 13, .imm = 0, .phi_pred0 = 0, .phi_pred1 = 0 },
        .{ .op = .Const, .dst = 3, .lhs = 0, .rhs = 0, .imm = 3, .phi_pred0 = 0, .phi_pred1 = 0 },
    });
    cfg.blocks.items[b2].term = .Jump;
    cfg.blocks.items[b2].succ_true = .{ .target = b3, .weight = 5.0 };

    try cfg.blocks.items[b3].insts.appendSlice(alloc, &.{
        .{ .op = .Phi2, .dst = 5, .lhs = 2, .rhs = 4, .imm = 0, .phi_pred0 = b1, .phi_pred1 = b2 },
        .{ .op = .Mul, .dst = 6, .lhs = 5, .rhs = 3, .imm = 0, .phi_pred0 = 0, .phi_pred1 = 0 },
        .{ .op = .Const, .dst = 14, .lhs = 0, .rhs = 0, .imm = 50, .phi_pred0 = 0, .phi_pred1 = 0 },
        .{ .op = .CmpLt, .dst = 15, .lhs = 1, .rhs = 14, .imm = 0, .phi_pred0 = 0, .phi_pred1 = 0 },
    });
    cfg.blocks.items[b3].term = .BranchIf;
    cfg.blocks.items[b3].cond_reg = 15;
    cfg.blocks.items[b3].succ_true = .{ .target = b4, .weight = 88.0 };
    cfg.blocks.items[b3].succ_false = .{ .target = b5, .weight = 12.0 };

    try cfg.blocks.items[b4].insts.appendSlice(alloc, &.{
        .{ .op = .Add, .dst = 7, .lhs = 6, .rhs = 0, .imm = 0, .phi_pred0 = 0, .phi_pred1 = 0 },
    });
    cfg.blocks.items[b4].term = .Jump;
    cfg.blocks.items[b4].succ_true = .{ .target = b6, .weight = 88.0 };

    try cfg.blocks.items[b5].insts.appendSlice(alloc, &.{
        .{ .op = .Sub, .dst = 8, .lhs = 6, .rhs = 1, .imm = 0, .phi_pred0 = 0, .phi_pred1 = 0 },
    });
    cfg.blocks.items[b5].term = .Jump;
    cfg.blocks.items[b5].succ_true = .{ .target = b6, .weight = 12.0 };

    try cfg.blocks.items[b6].insts.appendSlice(alloc, &.{
        .{ .op = .Phi2, .dst = 9, .lhs = 7, .rhs = 8, .imm = 0, .phi_pred0 = b4, .phi_pred1 = b5 },
        .{ .op = .Const, .dst = 16, .lhs = 0, .rhs = 0, .imm = 11, .phi_pred0 = 0, .phi_pred1 = 0 },
        .{ .op = .Add, .dst = 10, .lhs = 9, .rhs = 16, .imm = 0, .phi_pred0 = 0, .phi_pred1 = 0 },
    });
    cfg.blocks.items[b6].term = .Return;
    cfg.blocks.items[b6].ret_reg = 10;

    return cfg;
}

fn buildCascadeCfg(alloc: std.mem.Allocator) !Cfg {
    var cfg = Cfg{};
    const b0 = try cfg.addBlock(alloc, 200.0);
    const b1 = try cfg.addBlock(alloc, 170.0);
    const b2 = try cfg.addBlock(alloc, 30.0);
    const b3 = try cfg.addBlock(alloc, 200.0);
    const b4 = try cfg.addBlock(alloc, 180.0);
    const b5 = try cfg.addBlock(alloc, 20.0);
    const b6 = try cfg.addBlock(alloc, 200.0);

    try cfg.blocks.items[b0].insts.appendSlice(alloc, &.{
        .{ .op = .Const, .dst = 10, .lhs = 0, .rhs = 0, .imm = 25, .phi_pred0 = 0, .phi_pred1 = 0 },
        .{ .op = .CmpLt, .dst = 11, .lhs = 10, .rhs = 0, .imm = 0, .phi_pred0 = 0, .phi_pred1 = 0 },
    });
    cfg.blocks.items[b0].term = .BranchIf;
    cfg.blocks.items[b0].cond_reg = 11;
    cfg.blocks.items[b0].succ_true = .{ .target = b1, .weight = 170.0 };
    cfg.blocks.items[b0].succ_false = .{ .target = b2, .weight = 30.0 };

    try cfg.blocks.items[b1].insts.appendSlice(alloc, &.{
        .{ .op = .Const, .dst = 2, .lhs = 0, .rhs = 0, .imm = 6, .phi_pred0 = 0, .phi_pred1 = 0 },
        .{ .op = .Const, .dst = 3, .lhs = 0, .rhs = 0, .imm = 4, .phi_pred0 = 0, .phi_pred1 = 0 },
    });
    cfg.blocks.items[b1].term = .Jump;
    cfg.blocks.items[b1].succ_true = .{ .target = b3, .weight = 170.0 };

    try cfg.blocks.items[b2].insts.appendSlice(alloc, &.{
        .{ .op = .Add, .dst = 4, .lhs = 0, .rhs = 1, .imm = 0, .phi_pred0 = 0, .phi_pred1 = 0 },
        .{ .op = .Const, .dst = 3, .lhs = 0, .rhs = 0, .imm = 9, .phi_pred0 = 0, .phi_pred1 = 0 },
    });
    cfg.blocks.items[b2].term = .Jump;
    cfg.blocks.items[b2].succ_true = .{ .target = b3, .weight = 30.0 };

    try cfg.blocks.items[b3].insts.appendSlice(alloc, &.{
        .{ .op = .Phi2, .dst = 5, .lhs = 2, .rhs = 4, .imm = 0, .phi_pred0 = b1, .phi_pred1 = b2 },
        .{ .op = .Add, .dst = 6, .lhs = 5, .rhs = 3, .imm = 0, .phi_pred0 = 0, .phi_pred1 = 0 },
        .{ .op = .Const, .dst = 12, .lhs = 0, .rhs = 0, .imm = 80, .phi_pred0 = 0, .phi_pred1 = 0 },
        .{ .op = .CmpLt, .dst = 13, .lhs = 1, .rhs = 12, .imm = 0, .phi_pred0 = 0, .phi_pred1 = 0 },
    });
    cfg.blocks.items[b3].term = .BranchIf;
    cfg.blocks.items[b3].cond_reg = 13;
    cfg.blocks.items[b3].succ_true = .{ .target = b4, .weight = 180.0 };
    cfg.blocks.items[b3].succ_false = .{ .target = b5, .weight = 20.0 };

    try cfg.blocks.items[b4].insts.appendSlice(alloc, &.{
        .{ .op = .Const, .dst = 14, .lhs = 0, .rhs = 0, .imm = 2, .phi_pred0 = 0, .phi_pred1 = 0 },
        .{ .op = .Mul, .dst = 7, .lhs = 6, .rhs = 14, .imm = 0, .phi_pred0 = 0, .phi_pred1 = 0 },
    });
    cfg.blocks.items[b4].term = .Jump;
    cfg.blocks.items[b4].succ_true = .{ .target = b6, .weight = 180.0 };

    try cfg.blocks.items[b5].insts.appendSlice(alloc, &.{
        .{ .op = .Sub, .dst = 8, .lhs = 6, .rhs = 0, .imm = 0, .phi_pred0 = 0, .phi_pred1 = 0 },
    });
    cfg.blocks.items[b5].term = .Jump;
    cfg.blocks.items[b5].succ_true = .{ .target = b6, .weight = 20.0 };

    try cfg.blocks.items[b6].insts.appendSlice(alloc, &.{
        .{ .op = .Phi2, .dst = 9, .lhs = 7, .rhs = 8, .imm = 0, .phi_pred0 = b4, .phi_pred1 = b5 },
        .{ .op = .Add, .dst = 15, .lhs = 9, .rhs = 1, .imm = 0, .phi_pred0 = 0, .phi_pred1 = 0 },
    });
    cfg.blocks.items[b6].term = .Return;
    cfg.blocks.items[b6].ret_reg = 15;

    return cfg;
}

fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    var h: u64 = 14695981039346656037;

    const inputs = [_][2]i32{
        .{ 10, 12 }, .{ 150, 20 }, .{ 42, 75 }, .{ 200, 90 },
        .{ 5, 5 },   .{ 99, 49 },  .{ 100, 50 }, .{ -3, 120 },
    };

    inline for (.{ buildDiamondChainCfg, buildCascadeCfg }) |builder| {
        var cfg = builder(alloc) catch return 0;

        var pre_results: [inputs.len]i32 = undefined;
        for (inputs, 0..) |inp, idx| {
            pre_results[idx] = cfg.execute(inp[0], inp[1]);
        }

        const stats = dup_mod.runTailDuplication(&cfg, alloc, 8) catch return 0;
        h = fnvMix(h, stats.traces_built);
        h = fnvMix(h, stats.blocks_duplicated);
        h = fnvMix(h, stats.phis_eliminated);
        h = fnvMix(h, stats.constants_folded);
        h = fnvMix(h, @as(u64, @bitCast(@as(i64, stats.weighted_score))));
        h = fnvMix(h, cfg.blocks.items.len);

        // Verify semantic equivalence on all inputs after tail duplication + constant folding!
        for (inputs, 0..) |inp, idx| {
            const post = cfg.execute(inp[0], inp[1]);
            const eq_flag: u64 = if (post == pre_results[idx]) 1 else 0;
            h = fnvMix(h, eq_flag);
            h = fnvMix(h, @as(u64, @bitCast(@as(i64, post))));
        }
    }

    return h;
}
