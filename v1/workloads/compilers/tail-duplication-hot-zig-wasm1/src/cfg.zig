const std = @import("std");

pub const MAX_REGS = 32;

pub const Op = enum(u8) {
    Const,
    Copy,
    Add,
    Sub,
    Mul,
    CmpLt,
    Phi2,
};

pub const Inst = struct {
    op: Op,
    dst: u8,
    lhs: u8,
    rhs: u8,
    imm: i32,
    phi_pred0: u16,
    phi_pred1: u16,
    dead: bool = false,
};

pub const TermKind = enum(u8) {
    Jump,
    BranchIf,
    Return,
};

pub const Edge = struct {
    target: u16,
    weight: f64,
};

pub const Block = struct {
    id: u16,
    freq: f64,
    insts: std.ArrayListUnmanaged(Inst) = .empty,
    term: TermKind = .Return,
    cond_reg: u8 = 0,
    ret_reg: u8 = 0,
    succ_true: Edge = .{ .target = 0, .weight = 0.0 },
    succ_false: Edge = .{ .target = 0, .weight = 0.0 },
    preds: std.ArrayListUnmanaged(u16) = .empty,
    on_trace: bool = false,
    trace_id: i16 = -1,
};

pub const Cfg = struct {
    blocks: std.ArrayListUnmanaged(Block) = .empty,
    entry: u16 = 0,

    pub fn addBlock(self: *Cfg, alloc: std.mem.Allocator, freq: f64) !u16 {
        const id: u16 = @intCast(self.blocks.items.len);
        try self.blocks.append(alloc, .{
            .id = id,
            .freq = freq,
        });
        return id;
    }

    pub fn rebuildPreds(self: *Cfg, alloc: std.mem.Allocator) !void {
        for (self.blocks.items) |*b| {
            b.preds.clearRetainingCapacity();
        }
        for (self.blocks.items) |b| {
            switch (b.term) {
                .Jump => {
                    try self.blocks.items[b.succ_true.target].preds.append(alloc, b.id);
                },
                .BranchIf => {
                    try self.blocks.items[b.succ_true.target].preds.append(alloc, b.id);
                    if (b.succ_false.target != b.succ_true.target) {
                        try self.blocks.items[b.succ_false.target].preds.append(alloc, b.id);
                    }
                },
                .Return => {},
            }
        }
    }

    pub fn execute(self: *const Cfg, arg0: i32, arg1: i32) i32 {
        var regs: [MAX_REGS]i32 = @splat(0);
        regs[0] = arg0;
        regs[1] = arg1;

        var cur: u16 = self.entry;
        var prev: u16 = 0xFFFF;
        var steps: u32 = 0;

        while (steps < 256) : (steps += 1) {
            const b = &self.blocks.items[cur];
            // Evaluate phis simultaneously using snapshot of incoming regs.
            const snap = regs;
            for (b.insts.items) |inst| {
                if (inst.dead) continue;
                switch (inst.op) {
                    .Phi2 => {
                        const chosen = if (prev == inst.phi_pred0) snap[inst.lhs] else snap[inst.rhs];
                        regs[inst.dst] = chosen;
                    },
                    .Const => regs[inst.dst] = inst.imm,
                    .Copy => regs[inst.dst] = regs[inst.lhs],
                    .Add => regs[inst.dst] = regs[inst.lhs] +% regs[inst.rhs],
                    .Sub => regs[inst.dst] = regs[inst.lhs] -% regs[inst.rhs],
                    .Mul => regs[inst.dst] = regs[inst.lhs] *% regs[inst.rhs],
                    .CmpLt => regs[inst.dst] = if (regs[inst.lhs] < regs[inst.rhs]) 1 else 0,
                }
            }
            prev = cur;
            switch (b.term) {
                .Return => return regs[b.ret_reg],
                .Jump => cur = b.succ_true.target,
                .BranchIf => {
                    cur = if (regs[b.cond_reg] != 0) b.succ_true.target else b.succ_false.target;
                },
            }
        }
        return regs[0];
    }
};
