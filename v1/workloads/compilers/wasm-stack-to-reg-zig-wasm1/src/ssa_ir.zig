const std = @import("std");
const dec = @import("wasm_dec.zig");
const ValType = dec.ValType;

pub const SsaOp = enum(u8) {
    ConstI32,
    ConstI64,
    Copy,
    AddI32,
    SubI32,
    MulI32,
    AndI32,
    OrI32,
    XorI32,
    EqzI32,
    EqI32,
    LtSI32,
    GtSI32,
    Select,
    LoadI32,
    StoreI32,
    Call,
    AddI64,
    MulI64,
    WrapI64,
    ExtendI32S,
};

pub const SsaValue = struct {
    id: u32,
    ty: ValType,
    def_bb: u32,
};

pub const SsaInst = struct {
    op: SsaOp,
    dst: ?u32,
    arg0: u32 = 0,
    arg1: u32 = 0,
    arg2: u32 = 0,
    imm64: i64 = 0,
    dead: bool = false,
};

pub const BranchEdge = struct {
    target: u32,
    args: std.ArrayListUnmanaged(u32) = .empty,
};

pub const Terminator = union(enum) {
    None,
    Jump: BranchEdge,
    BrIf: struct {
        cond: u32,
        true_edge: BranchEdge,
        false_edge: BranchEdge,
    },
    BrTable: struct {
        index: u32,
        edges: std.ArrayListUnmanaged(BranchEdge) = .empty,
        default_edge: BranchEdge,
    },
    Return: std.ArrayListUnmanaged(u32),
    Unreachable,
};

pub const BasicBlock = struct {
    id: u32,
    params: std.ArrayListUnmanaged(u32) = .empty,
    insts: std.ArrayListUnmanaged(SsaInst) = .empty,
    term: Terminator = .None,
};

pub const SsaFunction = struct {
    values: std.ArrayListUnmanaged(SsaValue) = .empty,
    blocks: std.ArrayListUnmanaged(BasicBlock) = .empty,
    results: []const ValType,

    pub fn newBlock(self: *SsaFunction, alloc: std.mem.Allocator) !u32 {
        const id: u32 = @intCast(self.blocks.items.len);
        try self.blocks.append(alloc, .{ .id = id });
        return id;
    }

    pub fn newValue(self: *SsaFunction, alloc: std.mem.Allocator, ty: ValType, bb: u32) !u32 {
        const id: u32 = @intCast(self.values.items.len);
        try self.values.append(alloc, .{ .id = id, .ty = ty, .def_bb = bb });
        return id;
    }

    pub fn addBlockParam(self: *SsaFunction, alloc: std.mem.Allocator, bb: u32, ty: ValType) !u32 {
        const vid = try self.newValue(alloc, ty, bb);
        try self.blocks.items[bb].params.append(alloc, vid);
        return vid;
    }

    pub fn emitInst(self: *SsaFunction, alloc: std.mem.Allocator, bb: u32, inst: SsaInst) !void {
        try self.blocks.items[bb].insts.append(alloc, inst);
    }

    pub fn verify(self: *const SsaFunction) bool {
        if (self.blocks.items.len == 0) return false;
        for (self.blocks.items) |b| {
            switch (b.term) {
                .None => return false,
                .Unreachable => {},
                .Return => |ret| {
                    if (ret.items.len != self.results.len) return false;
                    for (ret.items, 0..) |vid, i| {
                        if (vid >= self.values.items.len) return false;
                        if (self.values.items[vid].ty != self.results[i]) return false;
                    }
                },
                .Jump => |edge| {
                    if (!self.verifyEdge(&edge)) return false;
                },
                .BrIf => |bi| {
                    if (bi.cond >= self.values.items.len) return false;
                    if (self.values.items[bi.cond].ty != .i32) return false;
                    if (!self.verifyEdge(&bi.true_edge)) return false;
                    if (!self.verifyEdge(&bi.false_edge)) return false;
                },
                .BrTable => |bt| {
                    if (bt.index >= self.values.items.len) return false;
                    for (bt.edges.items) |*e| {
                        if (!self.verifyEdge(e)) return false;
                    }
                    if (!self.verifyEdge(&bt.default_edge)) return false;
                },
            }
        }
        return true;
    }

    fn verifyEdge(self: *const SsaFunction, edge: *const BranchEdge) bool {
        if (edge.target >= self.blocks.items.len) return false;
        const target_params = self.blocks.items[edge.target].params.items;
        if (edge.args.items.len != target_params.len) return false;
        for (edge.args.items, 0..) |arg_v, i| {
            if (arg_v >= self.values.items.len) return false;
            const param_v = target_params[i];
            if (self.values.items[arg_v].ty != self.values.items[param_v].ty) return false;
        }
        return true;
    }

    // Copy propagation + dead instruction elimination over lifted SSA IR.
    pub fn optimize(self: *SsaFunction, alloc: std.mem.Allocator) !u32 {
        const nvals = self.values.items.len;
        var alias = try alloc.alloc(u32, nvals);
        for (0..nvals) |i| alias[i] = @intCast(i);

        for (self.blocks.items) |*b| {
            for (b.insts.items) |*inst| {
                if (inst.op == .Copy) {
                    if (inst.dst) |d| {
                        alias[d] = alias[inst.arg0];
                        inst.dead = true;
                    }
                }
            }
        }

        // Rewrite operands through alias map
        var uses = try alloc.alloc(u32, nvals);
        @memset(uses, 0);

        for (self.blocks.items) |*b| {
            for (b.insts.items) |*inst| {
                if (inst.dead) continue;
                switch (inst.op) {
                    .ConstI32, .ConstI64 => {},
                    .EqzI32, .LoadI32, .WrapI64, .ExtendI32S, .Copy, .Call => {
                        inst.arg0 = alias[inst.arg0];
                        uses[inst.arg0] += 1;
                    },
                    .Select => {
                        inst.arg0 = alias[inst.arg0];
                        inst.arg1 = alias[inst.arg1];
                        inst.arg2 = alias[inst.arg2];
                        uses[inst.arg0] += 1;
                        uses[inst.arg1] += 1;
                        uses[inst.arg2] += 1;
                    },
                    else => {
                        inst.arg0 = alias[inst.arg0];
                        inst.arg1 = alias[inst.arg1];
                        uses[inst.arg0] += 1;
                        uses[inst.arg1] += 1;
                    },
                }
            }
            switch (b.term) {
                .Jump => |*e| {
                    for (e.args.items) |*a| {
                        a.* = alias[a.*];
                        uses[a.*] += 1;
                    }
                },
                .BrIf => |*bi| {
                    bi.cond = alias[bi.cond];
                    uses[bi.cond] += 1;
                    for (bi.true_edge.args.items) |*a| {
                        a.* = alias[a.*];
                        uses[a.*] += 1;
                    }
                    for (bi.false_edge.args.items) |*a| {
                        a.* = alias[a.*];
                        uses[a.*] += 1;
                    }
                },
                .BrTable => |*bt| {
                    bt.index = alias[bt.index];
                    uses[bt.index] += 1;
                    for (bt.edges.items) |*e| {
                        for (e.args.items) |*a| {
                            a.* = alias[a.*];
                            uses[a.*] += 1;
                        }
                    }
                    for (bt.default_edge.args.items) |*a| {
                        a.* = alias[a.*];
                        uses[a.*] += 1;
                    }
                },
                .Return => |*ret| {
                    for (ret.items) |*r| {
                        r.* = alias[r.*];
                        uses[r.*] += 1;
                    }
                },
                .None, .Unreachable => {},
            }
        }

        // Mark pure unused instructions dead
        var pruned: u32 = 0;
        for (self.blocks.items) |*b| {
            for (b.insts.items) |*inst| {
                if (inst.dead) {
                    pruned += 1;
                    continue;
                }
                if (inst.op == .StoreI32 or inst.op == .Call) continue;
                if (inst.dst) |d| {
                    if (uses[d] == 0) {
                        inst.dead = true;
                        pruned += 1;
                    }
                }
            }
        }
        return pruned;
    }
};
