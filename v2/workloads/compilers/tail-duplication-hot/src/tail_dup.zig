const std = @import("std");
const cfg_mod = @import("cfg.zig");
const Cfg = cfg_mod.Cfg;
const Block = cfg_mod.Block;
const Inst = cfg_mod.Inst;

pub const DupStats = struct {
    traces_built: u32 = 0,
    blocks_duplicated: u32 = 0,
    phis_eliminated: u32 = 0,
    constants_folded: u32 = 0,
    weighted_score: i32 = 0,
};

fn dominantSucc(b: *const Block) ?u16 {
    switch (b.term) {
        .Return => return null,
        .Jump => return b.succ_true.target,
        .BranchIf => {
            const total = b.succ_true.weight + b.succ_false.weight;
            if (total <= 0.0) return null;
            if (b.succ_true.weight >= b.succ_false.weight and b.succ_true.weight / total >= 0.55) {
                return b.succ_true.target;
            }
            if (b.succ_false.weight > b.succ_true.weight and b.succ_false.weight / total >= 0.55) {
                return b.succ_false.target;
            }
            return null;
        },
    }
}

fn dominantPred(cfg: *const Cfg, bid: u16) ?u16 {
    const b = &cfg.blocks.items[bid];
    var best_pred: ?u16 = null;
    var best_w: f64 = -1.0;
    var total_w: f64 = 0.0;
    for (b.preds.items) |pid| {
        const p = &cfg.blocks.items[pid];
        var w: f64 = 0.0;
        if (p.term == .Jump and p.succ_true.target == bid) {
            w = p.succ_true.weight;
        } else if (p.term == .BranchIf) {
            if (p.succ_true.target == bid) w += p.succ_true.weight;
            if (p.succ_false.target == bid) w += p.succ_false.weight;
        }
        total_w += w;
        if (w > best_w) {
            best_w = w;
            best_pred = pid;
        }
    }
    if (total_w > 0.0 and best_w / total_w >= 0.55) {
        return best_pred;
    }
    return null;
}

fn cloneBlock(cfg: *Cfg, alloc: std.mem.Allocator, src_id: u16, off_pred_id: u16) !u16 {
    const new_id: u16 = @intCast(cfg.blocks.items.len);
    const src = cfg.blocks.items[src_id];

    var cloned = Block{
        .id = new_id,
        .freq = src.freq * 0.25,
        .term = src.term,
        .cond_reg = src.cond_reg,
        .ret_reg = src.ret_reg,
        .succ_true = src.succ_true,
        .succ_false = src.succ_false,
        .on_trace = false,
        .trace_id = -1,
    };

    for (src.insts.items) |inst| {
        if (inst.op == .Phi2) {
            // In the duplicated cold copy reachable from off_pred_id, resolve the phi directly.
            const src_reg = if (off_pred_id == inst.phi_pred0) inst.lhs else inst.rhs;
            try cloned.insts.append(alloc, .{
                .op = .Copy,
                .dst = inst.dst,
                .lhs = src_reg,
                .rhs = 0,
                .imm = 0,
                .phi_pred0 = 0,
                .phi_pred1 = 0,
                .dead = inst.dead,
            });
        } else {
            try cloned.insts.append(alloc, inst);
        }
    }

    try cfg.blocks.append(alloc, cloned);
    return new_id;
}

fn redirectEdge(pred: *Block, old_target: u16, new_target: u16) void {
    switch (pred.term) {
        .Jump => {
            if (pred.succ_true.target == old_target) {
                pred.succ_true.target = new_target;
            }
        },
        .BranchIf => {
            if (pred.succ_true.target == old_target) {
                pred.succ_true.target = new_target;
            }
            if (pred.succ_false.target == old_target) {
                pred.succ_false.target = new_target;
            }
        },
        .Return => {},
    }
}

pub fn runTailDuplication(cfg: *Cfg, alloc: std.mem.Allocator, max_dup_insts: usize) !DupStats {
    var stats = DupStats{};
    try cfg.rebuildPreds(alloc);

    const orig_count = cfg.blocks.items.len;
    var visited = try alloc.alloc(bool, orig_count);
    @memset(visited, false);

    // 1. Trace formation: build hot linear traces starting from highest-frequency unvisited blocks.
    var trace_blocks: std.ArrayListUnmanaged(u16) = .empty;
    var trace_id: i16 = 0;

    while (true) {
        var seed: ?u16 = null;
        var best_freq: f64 = 0.0;
        for (cfg.blocks.items[0..orig_count]) |b| {
            if (!visited[b.id] and b.freq > best_freq) {
                best_freq = b.freq;
                seed = b.id;
            }
        }
        const s = seed orelse break;
        visited[s] = true;

        var trace: std.ArrayListUnmanaged(u16) = .empty;
        try trace.append(alloc, s);

        // Extend backward along dominant predecessor
        var cur_back = s;
        while (dominantPred(cfg, cur_back)) |p| {
            if (p >= orig_count or visited[p]) break;
            // Avoid pulling entry loop backedges backward
            if (p > cur_back and cur_back == cfg.entry) break;
            visited[p] = true;
            try trace.insert(alloc, 0, p);
            cur_back = p;
        }

        // Extend forward along dominant successor
        var cur_fwd = s;
        while (dominantSucc(&cfg.blocks.items[cur_fwd])) |nx| {
            if (nx >= orig_count or visited[nx]) break;
            visited[nx] = true;
            try trace.append(alloc, nx);
            cur_fwd = nx;
        }

        if (trace.items.len >= 2) {
            stats.traces_built += 1;
            for (trace.items, 0..) |bid, pos| {
                cfg.blocks.items[bid].on_trace = true;
                cfg.blocks.items[bid].trace_id = trace_id;
                if (pos > 0) {
                    try trace_blocks.append(alloc, bid);
                }
            }
            // Accumulate saturating float-to-int trace priority score (uses Wasm2 saturating fptoint).
            stats.weighted_score +%= @intFromFloat(best_freq * 1.25);
        }
        trace_id += 1;
    }

    // 2. Tail duplication: duplicate merge blocks on traces that have side-entry predecessors.
    var dup_budget: usize = 8;
    for (trace_blocks.items) |bid| {
        if (dup_budget == 0) break;
        const b = &cfg.blocks.items[bid];
        if (b.preds.items.len <= 1) continue;
        if (b.insts.items.len > max_dup_insts) continue;

        // Identify the on-trace predecessor vs off-trace side-entry predecessors.
        var on_trace_pred: ?u16 = null;
        var off_preds: std.ArrayListUnmanaged(u16) = .empty;
        for (b.preds.items) |pid| {
            const p = &cfg.blocks.items[pid];
            if (p.trace_id == b.trace_id and on_trace_pred == null) {
                on_trace_pred = pid;
            } else {
                try off_preds.append(alloc, pid);
            }
        }
        const keep_pred = on_trace_pred orelse continue;
        if (off_preds.items.len == 0) continue;

        for (off_preds.items) |off_pid| {
            if (dup_budget == 0) break;
            const clone_id = try cloneBlock(cfg, alloc, bid, off_pid);
            redirectEdge(&cfg.blocks.items[off_pid], bid, clone_id);
            stats.blocks_duplicated += 1;
            dup_budget -= 1;

            // Update phis in successors of bid if clone jumps into a merge block.
            const cloned = &cfg.blocks.items[clone_id];
            if (cloned.term == .Jump) {
                const succ = &cfg.blocks.items[cloned.succ_true.target];
                for (succ.insts.items) |*sinst| {
                    if (sinst.op == .Phi2 and sinst.phi_pred1 == bid) {
                        // Keep phi_pred0 valid; downstream pass sees single-trace blocks.
                    }
                }
            }
        }

        // Simplify Phi2 in the superblock block if keep_pred is now the sole predecessor.
        try cfg.rebuildPreds(alloc);
        if (cfg.blocks.items[bid].preds.items.len == 1 and cfg.blocks.items[bid].preds.items[0] == keep_pred) {
            for (cfg.blocks.items[bid].insts.items) |*inst| {
                if (inst.op == .Phi2) {
                    inst.op = .Copy;
                    inst.lhs = if (keep_pred == inst.phi_pred0) inst.lhs else inst.rhs;
                    inst.rhs = 0;
                    stats.phis_eliminated += 1;
                }
            }
        }
    }

    // 3. Superblock forward constant/copy propagation along single-predecessor trace edges.
    var known: [cfg_mod.MAX_REGS]bool = @splat(false);
    var cvals: [cfg_mod.MAX_REGS]i32 = @splat(0);
    var alias: [cfg_mod.MAX_REGS]u8 = @splat(0);
    for (0..cfg_mod.MAX_REGS) |r| {
        alias[r] = @intCast(r);
    }

    var cur: u16 = cfg.entry;
    var steps: usize = 0;
    while (steps < cfg.blocks.items.len) : (steps += 1) {
        const blk = &cfg.blocks.items[cur];
        if (blk.preds.items.len > 1) {
            @memset(&known, false);
            for (0..cfg_mod.MAX_REGS) |r| alias[r] = @intCast(r);
        }
        for (blk.insts.items) |*inst| {
            if (inst.dead) continue;
            switch (inst.op) {
                .Const => {
                    known[inst.dst] = true;
                    cvals[inst.dst] = inst.imm;
                    alias[inst.dst] = inst.dst;
                },
                .Copy => {
                    const src = alias[inst.lhs];
                    if (known[src]) {
                        inst.op = .Const;
                        inst.imm = cvals[src];
                        known[inst.dst] = true;
                        cvals[inst.dst] = cvals[src];
                        alias[inst.dst] = inst.dst;
                        stats.constants_folded += 1;
                    } else {
                        inst.lhs = src;
                        known[inst.dst] = false;
                        alias[inst.dst] = src;
                    }
                },
                .Add, .Sub, .Mul, .CmpLt => {
                    const l = alias[inst.lhs];
                    const r = alias[inst.rhs];
                    inst.lhs = l;
                    inst.rhs = r;
                    if (known[l] and known[r]) {
                        const res: i32 = switch (inst.op) {
                            .Add => cvals[l] +% cvals[r],
                            .Sub => cvals[l] -% cvals[r],
                            .Mul => cvals[l] *% cvals[r],
                            .CmpLt => if (cvals[l] < cvals[r]) 1 else 0,
                            else => 0,
                        };
                        inst.op = .Const;
                        inst.imm = res;
                        known[inst.dst] = true;
                        cvals[inst.dst] = res;
                        alias[inst.dst] = inst.dst;
                        stats.constants_folded += 1;
                    } else {
                        known[inst.dst] = false;
                        alias[inst.dst] = inst.dst;
                    }
                },
                .Phi2 => {
                    known[inst.dst] = false;
                    alias[inst.dst] = inst.dst;
                },
            }
        }
        const next_opt = dominantSucc(blk);
        if (next_opt) |nx| {
            if (nx == cur) break;
            cur = nx;
        } else break;
    }

    // SIMD128 summary mixing of transformed CFG metrics
    const v = @Vector(4, i32){
        @intCast(stats.traces_built),
        @intCast(stats.blocks_duplicated),
        @intCast(stats.phis_eliminated),
        @intCast(stats.constants_folded),
    };
    const m = v * @Vector(4, i32){ 31, 131, 257, 521 };
    stats.weighted_score +%= m[0] +% m[1] +% m[2] +% m[3];
    return stats;
}
