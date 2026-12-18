const std = @import("std");
const ir = @import("ir.zig");
const domtree = @import("domtree.zig");

pub const ExprKey = struct {
    op: u8,
    lhs_vn: u32,
    rhs_vn: u32,
    imm: i64,
};

const ValEntry = struct {
    vn: u32,
    leader_val: i32,
    is_const: bool,
    const_val: i64,
};

pub const GvnStats = struct {
    eliminated_exprs: u32 = 0,
    eliminated_phis: u32 = 0,
    folded_consts: u32 = 0,
    simplified_identities: u32 = 0,
    unique_vns: u32 = 0,
};

pub const GvnPass = struct {
    val_vn: [ir.MAX_INSTS]u32 = @splat(0),
    val_leader: [ir.MAX_INSTS]i32 = @splat(-1),
    vn_is_const: [ir.MAX_INSTS * 2]bool = @splat(false),
    vn_const_val: [ir.MAX_INSTS * 2]i64 = @splat(0),
    vn_leader_val: [ir.MAX_INSTS * 2]i32 = @splat(-1),
    next_vn: u32 = 1,
    stats: GvnStats = .{},

    fn freshVn(self: *GvnPass, leader_val: i32, is_const: bool, const_val: i64) u32 {
        const vn = self.next_vn;
        self.next_vn += 1;
        if (vn < self.vn_is_const.len) {
            self.vn_is_const[vn] = is_const;
            self.vn_const_val[vn] = const_val;
            self.vn_leader_val[vn] = leader_val;
        }
        return vn;
    }

    fn resolveVal(self: *const GvnPass, v: i32) i32 {
        if (v < 0) return -1;
        const l = self.val_leader[@intCast(v)];
        return if (l >= 0) l else v;
    }

    fn getVn(self: *GvnPass, v: i32) u32 {
        if (v < 0) return 0;
        const vu: usize = @intCast(v);
        if (self.val_vn[vu] == 0) {
            self.val_vn[vu] = self.freshVn(v, false, 0);
            self.val_leader[vu] = v;
        }
        return self.val_vn[vu];
    }

    fn evalConstBinop(op: ir.Op, a: i64, b: i64) ?i64 {
        return switch (op) {
            .add => a +% b,
            .sub => a -% b,
            .mul => a *% b,
            .xor_op => a ^ b,
            .and_op => a & b,
            .shl => a << @intCast(@as(u64, @bitCast(b)) & 31),
            .cmp_eq => if (a == b) 1 else 0,
            else => null,
        };
    }

    fn dfsDom(
        self: *GvnPass,
        func: *ir.Function,
        dt: *const domtree.DomTree,
        blk_id: u16,
        table: *std.AutoHashMapUnmanaged(ExprKey, ValEntry),
        undo: *std.ArrayListUnmanaged(ExprKey),
        alloc: std.mem.Allocator,
    ) !void {
        const undo_mark = undo.items.len;
        const blk = &func.blocks[blk_id];

        for (0..blk.inst_cnt) |ii| {
            const inst_idx = blk.inst_indices[ii];
            const ins = &func.insts[inst_idx];
            if (!ins.alive) continue;

            // Rewrite operands to current dominator leaders
            if (ins.lhs >= 0) ins.lhs = self.resolveVal(ins.lhs);
            if (ins.rhs >= 0) ins.rhs = self.resolveVal(ins.rhs);

            if (ins.op == .const_i) {
                const key = ExprKey{ .op = @intFromEnum(ir.Op.const_i), .lhs_vn = 0, .rhs_vn = 0, .imm = ins.imm };
                if (table.get(key)) |ent| {
                    self.val_vn[@intCast(ins.dst)] = ent.vn;
                    self.val_leader[@intCast(ins.dst)] = ent.leader_val;
                    ins.alive = false;
                    self.stats.eliminated_exprs += 1;
                } else {
                    const vn = self.freshVn(ins.dst, true, ins.imm);
                    self.val_vn[@intCast(ins.dst)] = vn;
                    self.val_leader[@intCast(ins.dst)] = ins.dst;
                    try table.put(alloc, key, .{ .vn = vn, .leader_val = ins.dst, .is_const = true, .const_val = ins.imm });
                    try undo.append(alloc, key);
                }
                continue;
            }

            if (ins.op == .phi) {
                var common_vn: u32 = 0;
                var common_leader: i32 = -1;
                var uniform = true;
                for (0..ins.phi_cnt) |k| {
                    const av = self.resolveVal(ins.phi_args[k].val);
                    ins.phi_args[k].val = av;
                    if (av == ins.dst or av < 0) continue;
                    const avn = self.getVn(av);
                    if (common_vn == 0) {
                        common_vn = avn;
                        common_leader = self.vn_leader_val[avn];
                    } else if (common_vn != avn) {
                        uniform = false;
                        break;
                    }
                }
                if (uniform and common_vn != 0 and common_leader >= 0) {
                    const def_blk = func.insts[@intCast(func.def_inst[@intCast(common_leader)])].block;
                    if (dt.dominates(def_blk, blk_id)) {
                        self.val_vn[@intCast(ins.dst)] = common_vn;
                        self.val_leader[@intCast(ins.dst)] = common_leader;
                        ins.alive = false;
                        self.stats.eliminated_phis += 1;
                        continue;
                    }
                }
                _ = self.getVn(ins.dst);
                continue;
            }

            if (!ins.op.isPureExpr()) continue;

            var lvn = self.getVn(ins.lhs);
            var rvn = self.getVn(ins.rhs);
            var lval = ins.lhs;
            var rval = ins.rhs;

            if (ins.op.isCommutative() and lvn > rvn) {
                const tv = lvn;
                lvn = rvn;
                rvn = tv;
                const tl = lval;
                lval = rval;
                rval = tl;
                ins.lhs = lval;
                ins.rhs = rval;
            }

            // Constant folding
            if (self.vn_is_const[lvn] and self.vn_is_const[rvn]) {
                if (evalConstBinop(ins.op, self.vn_const_val[lvn], self.vn_const_val[rvn])) |folded| {
                    ins.op = .const_i;
                    ins.lhs = -1;
                    ins.rhs = -1;
                    ins.imm = folded;
                    self.stats.folded_consts += 1;

                    const ckey = ExprKey{ .op = @intFromEnum(ir.Op.const_i), .lhs_vn = 0, .rhs_vn = 0, .imm = folded };
                    if (table.get(ckey)) |ent| {
                        self.val_vn[@intCast(ins.dst)] = ent.vn;
                        self.val_leader[@intCast(ins.dst)] = ent.leader_val;
                        ins.alive = false;
                        self.stats.eliminated_exprs += 1;
                    } else {
                        const vn = self.freshVn(ins.dst, true, folded);
                        self.val_vn[@intCast(ins.dst)] = vn;
                        self.val_leader[@intCast(ins.dst)] = ins.dst;
                        try table.put(alloc, ckey, .{ .vn = vn, .leader_val = ins.dst, .is_const = true, .const_val = folded });
                        try undo.append(alloc, ckey);
                    }
                    continue;
                }
            }

            // Algebraic identities
            var simplified_to_val: i32 = -1;
            var simplified_to_const: ?i64 = null;
            if (ins.op == .add) {
                if (self.vn_is_const[lvn] and self.vn_const_val[lvn] == 0) simplified_to_val = rval;
                if (self.vn_is_const[rvn] and self.vn_const_val[rvn] == 0) simplified_to_val = lval;
            } else if (ins.op == .sub) {
                if (self.vn_is_const[rvn] and self.vn_const_val[rvn] == 0) simplified_to_val = lval;
                if (lvn == rvn) simplified_to_const = 0;
            } else if (ins.op == .mul) {
                if (self.vn_is_const[lvn] and self.vn_const_val[lvn] == 1) simplified_to_val = rval;
                if (self.vn_is_const[rvn] and self.vn_const_val[rvn] == 1) simplified_to_val = lval;
                if ((self.vn_is_const[lvn] and self.vn_const_val[lvn] == 0) or
                    (self.vn_is_const[rvn] and self.vn_const_val[rvn] == 0))
                {
                    simplified_to_const = 0;
                }
            } else if (ins.op == .xor_op) {
                if (self.vn_is_const[lvn] and self.vn_const_val[lvn] == 0) simplified_to_val = rval;
                if (self.vn_is_const[rvn] and self.vn_const_val[rvn] == 0) simplified_to_val = lval;
                if (lvn == rvn) simplified_to_const = 0;
            } else if (ins.op == .and_op) {
                if (lvn == rvn) simplified_to_val = lval;
                if ((self.vn_is_const[lvn] and self.vn_const_val[lvn] == 0) or
                    (self.vn_is_const[rvn] and self.vn_const_val[rvn] == 0))
                {
                    simplified_to_const = 0;
                }
            }

            if (simplified_to_val >= 0) {
                const svn = self.getVn(simplified_to_val);
                self.val_vn[@intCast(ins.dst)] = svn;
                self.val_leader[@intCast(ins.dst)] = self.vn_leader_val[svn];
                ins.alive = false;
                self.stats.simplified_identities += 1;
                self.stats.eliminated_exprs += 1;
                continue;
            }
            if (simplified_to_const) |cval| {
                ins.op = .const_i;
                ins.lhs = -1;
                ins.rhs = -1;
                ins.imm = cval;
                self.stats.simplified_identities += 1;
                const ckey = ExprKey{ .op = @intFromEnum(ir.Op.const_i), .lhs_vn = 0, .rhs_vn = 0, .imm = cval };
                if (table.get(ckey)) |ent| {
                    self.val_vn[@intCast(ins.dst)] = ent.vn;
                    self.val_leader[@intCast(ins.dst)] = ent.leader_val;
                    ins.alive = false;
                    self.stats.eliminated_exprs += 1;
                } else {
                    const vn = self.freshVn(ins.dst, true, cval);
                    self.val_vn[@intCast(ins.dst)] = vn;
                    self.val_leader[@intCast(ins.dst)] = ins.dst;
                    try table.put(alloc, ckey, .{ .vn = vn, .leader_val = ins.dst, .is_const = true, .const_val = cval });
                    try undo.append(alloc, ckey);
                }
                continue;
            }

            // Scoped hash-consed expression lookup
            const ekey = ExprKey{ .op = @intFromEnum(ins.op), .lhs_vn = lvn, .rhs_vn = rvn, .imm = 0 };
            if (table.get(ekey)) |ent| {
                self.val_vn[@intCast(ins.dst)] = ent.vn;
                self.val_leader[@intCast(ins.dst)] = ent.leader_val;
                ins.alive = false;
                self.stats.eliminated_exprs += 1;
            } else {
                const vn = self.freshVn(ins.dst, false, 0);
                self.val_vn[@intCast(ins.dst)] = vn;
                self.val_leader[@intCast(ins.dst)] = ins.dst;
                try table.put(alloc, ekey, .{ .vn = vn, .leader_val = ins.dst, .is_const = false, .const_val = 0 });
                try undo.append(alloc, ekey);
            }
        }

        // Recurse into dominator-tree children
        var c = dt.child_head[blk_id];
        while (c >= 0) {
            const cu: u16 = @intCast(c);
            try self.dfsDom(func, dt, cu, table, undo, alloc);
            c = dt.child_next[cu];
        }

        // Roll back expressions inserted at this dominator scope level
        while (undo.items.len > undo_mark) {
            const k = undo.pop().?;
            _ = table.remove(k);
        }
    }

    pub fn run(self: *GvnPass, func: *ir.Function, dt: *const domtree.DomTree, alloc: std.mem.Allocator) !void {
        for (&self.val_vn) |*v| v.* = 0;
        for (&self.val_leader) |*l| l.* = -1;
        for (&self.vn_is_const) |*b| b.* = false;
        for (&self.vn_const_val) |*c| c.* = 0;
        for (&self.vn_leader_val) |*l| l.* = -1;
        self.next_vn = 1;
        self.stats = .{};

        var table: std.AutoHashMapUnmanaged(ExprKey, ValEntry) = .{};
        defer table.deinit(alloc);
        var undo: std.ArrayListUnmanaged(ExprKey) = .empty;
        defer undo.deinit(alloc);

        try self.dfsDom(func, dt, 0, &table, &undo, alloc);

        // Final operand rewrite pass for non-pure uses (stores, rets, br_conds, loop phis)
        for (0..func.num_insts) |i| {
            const ins = &func.insts[i];
            if (!ins.alive) continue;
            if (ins.lhs >= 0) ins.lhs = self.resolveVal(ins.lhs);
            if (ins.rhs >= 0) ins.rhs = self.resolveVal(ins.rhs);
            if (ins.op == .phi) {
                for (0..ins.phi_cnt) |k| {
                    ins.phi_args[k].val = self.resolveVal(ins.phi_args[k].val);
                }
            }
        }
        self.stats.unique_vns = self.next_vn - 1;
    }
};
