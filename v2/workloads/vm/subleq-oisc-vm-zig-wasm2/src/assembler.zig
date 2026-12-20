const vm = @import("vm.zig");

pub const MAX_FIXUPS: usize = 512;
pub const MAX_LABELS: usize = 256;
pub const MAX_CONSTS: usize = 128;

pub const Fixup = struct {
    addr: usize,
    label_id: usize,
};

pub const ConstEntry = struct {
    val: i32,
    addr: i32,
};

pub const Assembler = struct {
    code_ptr: usize = 0,
    data_ptr: usize = 3072,

    // Reserved scratch & constant cells in data space
    zero_addr: i32 = 0,
    tmp_addr: i32 = 0,
    tmp2_addr: i32 = 0,
    neg_one_addr: i32 = 0,
    pos_one_addr: i32 = 0,

    labels: [MAX_LABELS]i32 = @splat(-1),
    num_labels: usize = 0,

    fixups: [MAX_FIXUPS]Fixup = undefined,
    num_fixups: usize = 0,

    consts: [MAX_CONSTS]ConstEntry = undefined,
    num_consts: usize = 0,

    pub fn init(self: *Assembler, target: *vm.SubleqVM) void {
        target.reset();
        self.code_ptr = 0;
        self.data_ptr = 2800;
        self.num_labels = 0;
        self.num_fixups = 0;
        self.num_consts = 0;

        self.zero_addr = self.allocVar(target, 0);
        self.tmp_addr = self.allocVar(target, 0);
        self.tmp2_addr = self.allocVar(target, 0);
        self.neg_one_addr = self.allocConst(target, -1);
        self.pos_one_addr = self.allocConst(target, 1);
    }

    pub fn allocVar(self: *Assembler, target: *vm.SubleqVM, init_val: i32) i32 {
        const addr: i32 = @intCast(self.data_ptr);
        target.mem[self.data_ptr] = init_val;
        self.data_ptr += 1;
        return addr;
    }

    pub fn allocArray(self: *Assembler, target: *vm.SubleqVM, values: []const i32) i32 {
        const base: i32 = @intCast(self.data_ptr);
        for (values) |v| {
            target.mem[self.data_ptr] = v;
            self.data_ptr += 1;
        }
        return base;
    }

    pub fn allocConst(self: *Assembler, target: *vm.SubleqVM, val: i32) i32 {
        for (self.consts[0..self.num_consts]) |c| {
            if (c.val == val) return c.addr;
        }
        const addr = self.allocVar(target, val);
        if (self.num_consts < MAX_CONSTS) {
            self.consts[self.num_consts] = .{ .val = val, .addr = addr };
            self.num_consts += 1;
        }
        return addr;
    }

    pub fn newLabel(self: *Assembler) usize {
        const id = self.num_labels;
        self.labels[id] = -1;
        self.num_labels += 1;
        return id;
    }

    pub fn bindLabel(self: *Assembler, label_id: usize) void {
        self.labels[label_id] = @intCast(self.code_ptr);
    }

    pub fn emitRaw(self: *Assembler, target: *vm.SubleqVM, a: i32, b: i32, c: i32) usize {
        const pos = self.code_ptr;
        target.mem[pos] = a;
        target.mem[pos + 1] = b;
        target.mem[pos + 2] = c;
        self.code_ptr += 3;
        return pos;
    }

    pub fn emitNext(self: *Assembler, target: *vm.SubleqVM, a: i32, b: i32) usize {
        const next_pc: i32 = @intCast(self.code_ptr + 3);
        return self.emitRaw(target, a, b, next_pc);
    }

    pub fn emitBranchLabel(self: *Assembler, target: *vm.SubleqVM, a: i32, b: i32, label_id: usize) void {
        const pos = self.emitRaw(target, a, b, 0);
        self.fixups[self.num_fixups] = .{ .addr = pos + 2, .label_id = label_id };
        self.num_fixups += 1;
    }

    pub fn emitHalt(self: *Assembler, target: *vm.SubleqVM) void {
        _ = self.emitRaw(target, self.zero_addr, self.zero_addr, -1);
    }

    pub fn emitClr(self: *Assembler, target: *vm.SubleqVM, dst: i32) void {
        _ = self.emitNext(target, dst, dst);
    }

    pub fn emitAdd(self: *Assembler, target: *vm.SubleqVM, src: i32, dst: i32) void {
        _ = self.emitNext(target, src, self.zero_addr);
        _ = self.emitNext(target, self.zero_addr, dst);
        _ = self.emitNext(target, self.zero_addr, self.zero_addr);
    }

    pub fn emitSub(self: *Assembler, target: *vm.SubleqVM, src: i32, dst: i32) void {
        _ = self.emitNext(target, src, dst);
    }

    pub fn emitMov(self: *Assembler, target: *vm.SubleqVM, src: i32, dst: i32) void {
        self.emitClr(target, dst);
        self.emitAdd(target, src, dst);
    }

    pub fn emitJmp(self: *Assembler, target: *vm.SubleqVM, label_id: usize) void {
        self.emitBranchLabel(target, self.zero_addr, self.zero_addr, label_id);
    }

    pub fn emitJleZero(self: *Assembler, target: *vm.SubleqVM, val: i32, label_id: usize) void {
        self.emitBranchLabel(target, self.zero_addr, val, label_id);
    }

    // Jump if a < b  (i.e. a - b + 1 <= 0)
    pub fn emitJlt(self: *Assembler, target: *vm.SubleqVM, a: i32, b: i32, label_id: usize) void {
        self.emitMov(target, a, self.tmp_addr);
        self.emitSub(target, b, self.tmp_addr);
        self.emitSub(target, self.neg_one_addr, self.tmp_addr);
        self.emitJleZero(target, self.tmp_addr, label_id);
    }

    // Jump if a <= b (i.e. a - b <= 0)
    pub fn emitJle(self: *Assembler, target: *vm.SubleqVM, a: i32, b: i32, label_id: usize) void {
        self.emitMov(target, a, self.tmp_addr);
        self.emitSub(target, b, self.tmp_addr);
        self.emitJleZero(target, self.tmp_addr, label_id);
    }

    // Jump if val == 0
    pub fn emitJez(self: *Assembler, target: *vm.SubleqVM, val: i32, label_id: usize) void {
        const l_neg_check = self.newLabel();
        const l_skip = self.newLabel();
        self.emitJleZero(target, val, l_neg_check);
        self.emitJmp(target, l_skip);
        self.bindLabel(l_neg_check);
        self.emitClr(target, self.tmp_addr);
        self.emitSub(target, val, self.tmp_addr);
        self.emitJleZero(target, self.tmp_addr, label_id);
        self.bindLabel(l_skip);
    }

    // Self-modifying indirect load: dst = mem[ptr_var]
    pub fn emitLoadInd(self: *Assembler, target: *vm.SubleqVM, ptr_var: i32, dst: i32) void {
        self.emitClr(target, dst);
        // Reserve instruction [patch_a, Z, next] first to know its exact address, or emit after patching!
        // Compute patch_a address: we emit 2 CLR+ADD sequences before it:
        // Actually easier: emit patch_inst placeholder, wait we want sequential execution!
        // Let's compute exact address of patch_a:
        // After emitClr(patch_a) (1 instr = 3), emitAdd(ptr_var, patch_a) (3 instr = 9) => offset +12!
        // Even cleaner: reserve a 1-cell jump? No, just compute patch_a_addr directly!
        const patch_a_addr: i32 = @intCast(self.code_ptr + 12);
        self.emitClr(target, patch_a_addr); // +3
        self.emitAdd(target, ptr_var, patch_a_addr); // +9 => total +12!
        _ = self.emitNext(target, 0, self.zero_addr); // at code_ptr: a = patch_a_addr
        self.emitSub(target, self.zero_addr, dst);
        self.emitClr(target, self.zero_addr);
    }

    // Self-modifying indirect store: mem[ptr_var] = src
    pub fn emitStoreInd(self: *Assembler, target: *vm.SubleqVM, src: i32, ptr_var: i32) void {
        // Sequence:
        //   CLR clr_a (3), CLR clr_b (3), CLR add_b (3) => 9
        //   ADD ptr_var, clr_a (9), ADD ptr_var, clr_b (9), ADD ptr_var, add_b (9) => 27
        //   [clr_inst]: 0, 0, next (3)
        //   SUB src, Z (3)
        //   [add_inst]: Z, 0, next (3)
        //   CLR Z (3)
        const clr_inst_pc = self.code_ptr + 36;
        const clr_a_addr: i32 = @intCast(clr_inst_pc);
        const clr_b_addr: i32 = @intCast(clr_inst_pc + 1);
        const add_b_addr: i32 = @intCast(clr_inst_pc + 7);

        self.emitClr(target, clr_a_addr);
        self.emitClr(target, clr_b_addr);
        self.emitClr(target, add_b_addr);
        self.emitAdd(target, ptr_var, clr_a_addr);
        self.emitAdd(target, ptr_var, clr_b_addr);
        self.emitAdd(target, ptr_var, add_b_addr);
        _ = self.emitNext(target, 0, 0);
        self.emitSub(target, src, self.zero_addr);
        _ = self.emitNext(target, self.zero_addr, 0);
        self.emitClr(target, self.zero_addr);
    }

    // Self-modifying subroutine call: patches callee's RET jump target `c` operand, then jumps to callee
    pub fn emitCall(self: *Assembler, target: *vm.SubleqVM, callee_label: usize, ret_c_slot: i32) void {
        // MOV ret_pc_const, ret_c_slot (12 cells = 4 instrs) + JMP callee (3 cells = 1 instr) => ret_pc = code_ptr + 15
        const ret_pc: i32 = @intCast(self.code_ptr + 15);
        const ret_const = self.allocConst(target, ret_pc);
        self.emitMov(target, ret_const, ret_c_slot);
        self.emitJmp(target, callee_label);
    }

    // Emit subroutine return instruction, returning the address of its `c` operand slot for emitCall
    pub fn emitRet(self: *Assembler, target: *vm.SubleqVM) i32 {
        const pos = self.emitRaw(target, self.zero_addr, self.zero_addr, -1);
        return @intCast(pos + 2);
    }

    pub fn link(self: *Assembler, target: *vm.SubleqVM) bool {
        for (self.fixups[0..self.num_fixups]) |f| {
            const target_pc = self.labels[f.label_id];
            if (target_pc < 0) return false;
            target.mem[f.addr] = target_pc;
        }
        return true;
    }
};
