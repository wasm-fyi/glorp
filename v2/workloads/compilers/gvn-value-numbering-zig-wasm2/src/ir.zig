pub const MAX_BLOCKS: usize = 128;
pub const MAX_INSTS: usize = 1024;
pub const MAX_EDGES: usize = 4;
pub const MAX_PHI_ARGS: usize = 4;

pub const Op = enum(u8) {
    nop = 0,
    const_i = 1,
    add = 2,
    sub = 3,
    mul = 4,
    xor_op = 5,
    and_op = 6,
    shl = 7,
    cmp_eq = 8,
    phi = 9,
    store = 10,
    ret = 11,
    jmp = 12,
    br_cond = 13,

    pub fn isCommutative(self: Op) bool {
        return switch (self) {
            .add, .mul, .xor_op, .and_op, .cmp_eq => true,
            else => false,
        };
    }

    pub fn isPureExpr(self: Op) bool {
        return switch (self) {
            .add, .sub, .mul, .xor_op, .and_op, .shl, .cmp_eq => true,
            else => false,
        };
    }
};

pub const PhiArg = struct {
    val: i32 = -1,
    blk: u16 = 0,
};

pub const Inst = struct {
    op: Op = .nop,
    block: u16 = 0,
    dst: i32 = -1,
    lhs: i32 = -1,
    rhs: i32 = -1,
    imm: i64 = 0,
    phi_args: [MAX_PHI_ARGS]PhiArg = @splat(.{}),
    phi_cnt: u8 = 0,
    alive: bool = true,
};

pub const Block = struct {
    id: u16 = 0,
    preds: [8]u16 = @splat(0),
    pred_cnt: u8 = 0,
    succs: [MAX_EDGES]u16 = @splat(0),
    succ_cnt: u8 = 0,
    inst_indices: [64]u16 = @splat(0),
    inst_cnt: u16 = 0,
};

pub const Function = struct {
    blocks: [MAX_BLOCKS]Block = undefined,
    num_blocks: u16 = 0,
    insts: [MAX_INSTS]Inst = undefined,
    num_insts: u16 = 0,
    def_inst: [MAX_INSTS]i32 = @splat(-1),
    num_vals: u16 = 0,

    pub fn reset(self: *Function) void {
        self.num_blocks = 0;
        self.num_insts = 0;
        self.num_vals = 0;
        for (&self.def_inst) |*d| d.* = -1;
    }

    pub fn addBlock(self: *Function) u16 {
        const id = self.num_blocks;
        self.num_blocks += 1;
        self.blocks[id] = .{ .id = id };
        return id;
    }

    pub fn addEdge(self: *Function, from: u16, to: u16) void {
        const bf = &self.blocks[from];
        for (0..bf.succ_cnt) |i| {
            if (bf.succs[i] == to) return;
        }
        if (bf.succ_cnt < MAX_EDGES and self.blocks[to].pred_cnt < 8) {
            bf.succs[bf.succ_cnt] = to;
            bf.succ_cnt += 1;
            const bt = &self.blocks[to];
            bt.preds[bt.pred_cnt] = from;
            bt.pred_cnt += 1;
        }
    }

    pub fn emit(self: *Function, blk: u16, op: Op, lhs: i32, rhs: i32, imm: i64, has_dst: bool) u16 {
        const idx = self.num_insts;
        self.num_insts += 1;
        var dst: i32 = -1;
        if (has_dst) {
            dst = @intCast(self.num_vals);
            self.def_inst[self.num_vals] = @intCast(idx);
            self.num_vals += 1;
        }
        self.insts[idx] = .{
            .op = op,
            .block = blk,
            .dst = dst,
            .lhs = lhs,
            .rhs = rhs,
            .imm = imm,
            .alive = true,
        };
        const b = &self.blocks[blk];
        if (b.inst_cnt < 64) {
            b.inst_indices[b.inst_cnt] = idx;
            b.inst_cnt += 1;
        }
        return idx;
    }

    pub fn emitPhi(self: *Function, blk: u16) u16 {
        return self.emit(blk, .phi, -1, -1, 0, true);
    }

    pub fn addPhiArg(self: *Function, inst_idx: u16, val: i32, blk: u16) void {
        const ins = &self.insts[inst_idx];
        if (ins.phi_cnt < MAX_PHI_ARGS) {
            ins.phi_args[ins.phi_cnt] = .{ .val = val, .blk = blk };
            ins.phi_cnt += 1;
        }
    }
};
