use smallvec::SmallVec;

pub const OP_LOADINT: u8 = 0;
pub const OP_LOADBOOL: u8 = 1;
pub const OP_LOADNULLS: u8 = 2;
pub const OP_LOADK: u8 = 3;
pub const OP_MOVE: u8 = 4;
pub const OP_LOADROOT: u8 = 5;
pub const OP_ADD: u8 = 6;
pub const OP_SUB: u8 = 7;
pub const OP_MUL: u8 = 8;
pub const OP_DIV: u8 = 9;
pub const OP_MOD: u8 = 10;
pub const OP_BXOR: u8 = 11;
pub const OP_BAND: u8 = 12;
pub const OP_EQ: u8 = 13;
pub const OP_LT: u8 = 14;
pub const OP_LE: u8 = 15;
pub const OP_JMP: u8 = 16;
pub const OP_JZ: u8 = 17;
pub const OP_NEWTABLE: u8 = 18;
pub const OP_NEWARRAY: u8 = 19;
pub const OP_NEWCLASS: u8 = 20;
pub const OP_INSTANTIATE: u8 = 21;
pub const OP_NEWSLOT: u8 = 22;
pub const OP_GET: u8 = 23;
pub const OP_SET: u8 = 24;
pub const OP_DELETE: u8 = 25;
pub const OP_SETDELEGATE: u8 = 26;
pub const OP_GETDELEGATE: u8 = 27;
pub const OP_CLOSURE: u8 = 28;
pub const OP_CALL: u8 = 29;
pub const OP_TAILCALL: u8 = 30;
pub const OP_RETURN: u8 = 31;
pub const OP_NEWGEN: u8 = 32;
pub const OP_YIELD: u8 = 33;
pub const OP_RESUME: u8 = 34;
pub const OP_WEAKREF: u8 = 35;
pub const OP_DEREFWEAK: u8 = 36;
pub const OP_GETUPVAL: u8 = 37;
pub const OP_SETUPVAL: u8 = 38;
pub const OP_APPEND: u8 = 39;
pub const OP_LEN: u8 = 40;
pub const OP_GC: u8 = 41;
#[allow(dead_code)]
pub const OP_HALT: u8 = 42;

/// 32-bit Squirrel-style instruction word: [op:8 | a0:8 | a1:8 | a2:8] or [op:8 | a0:8 | s16:16].
#[inline(always)]
pub const fn insn_abc(op: u8, a0: u8, a1: u8, a2: u8) -> u32 {
    (op as u32) | ((a0 as u32) << 8) | ((a1 as u32) << 16) | ((a2 as u32) << 24)
}

#[inline(always)]
pub const fn insn_as16(op: u8, a0: u8, s16: i16) -> u32 {
    (op as u32) | ((a0 as u32) << 8) | (((s16 as u16) as u32) << 16)
}

#[inline(always)]
pub const fn insn_au16(op: u8, a0: u8, u16_val: u16) -> u32 {
    (op as u32) | ((a0 as u32) << 8) | ((u16_val as u32) << 16)
}

#[derive(Clone)]
pub enum SqConst {
    Int(i32),
    Float(f64),
    Str(String),
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub struct UpvalDesc {
    pub is_local: bool,
    pub index: u8,
}

#[derive(Clone)]
pub struct SqProto {
    pub name: &'static str,
    pub nparams: u8,
    pub nregs: u8,
    pub consts: Vec<SqConst>,
    pub upvals: SmallVec<[UpvalDesc; 8]>,
    pub code: Vec<u32>,
}
