const obj = @import("object.zig");
const val = @import("value.zig");
const Value = val.Value;

pub const Opcode = enum(u8) {
    putnil,
    putself,
    putobject,
    dup,
    pop,
    swap,
    getlocal,
    setlocal,
    getivar,
    setivar,
    newobject,
    newarray,
    duparray,
    splatarray,
    expandarray,
    concatarray,
    newrange,
    opt_plus,
    opt_minus,
    opt_mult,
    opt_div,
    opt_mod,
    opt_lt,
    opt_le,
    opt_eq,
    opt_neq,
    opt_succ,
    opt_length,
    opt_aref,
    opt_aset,
    branchif,
    branchunless,
    jump,
    opt_send_without_block,
    send,
    invokeblock,
    redefine_method,
    leave,
};

pub const Insn = struct {
    op: Opcode,
    a: i32 = 0,
    b: i32 = 0,
    c: i32 = 0,
    val_imm: Value = Value.NIL,
};

pub const ISeq = struct {
    id: u16,
    num_params: u16,
    num_locals: u16,
    insns: []const Insn,
    ic_count: u16,
};

pub const ControlFrame = struct {
    pc: usize,
    iseq_id: u16,
    self_val: Value,
    bp: usize,
    ep_frame: i32,
    block_iseq: i32, // -1 if none
    block_ep: i32,
};
