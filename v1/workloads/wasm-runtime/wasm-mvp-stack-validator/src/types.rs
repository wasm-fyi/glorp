use alloc::vec::Vec;
use smallvec::SmallVec;

#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum ValType {
    I32,
    I64,
    F32,
    F64,
}

impl ValType {
    pub fn from_byte(b: u8) -> Option<Self> {
        match b {
            0x7f => Some(ValType::I32),
            0x7e => Some(ValType::I64),
            0x7d => Some(ValType::F32),
            0x7c => Some(ValType::F64),
            _ => None,
        }
    }
}

#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum OpdType {
    Known(ValType),
    Unknown,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FuncType {
    pub params: SmallVec<[ValType; 4]>,
    pub results: SmallVec<[ValType; 1]>,
}

#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum BlockKind {
    Function,
    Block,
    Loop,
    If,
    Else,
}

#[derive(Clone, Debug)]
pub struct CtrlFrame {
    pub kind: BlockKind,
    pub start_types: SmallVec<[ValType; 2]>,
    pub end_types: SmallVec<[ValType; 2]>,
    pub height: usize,
    pub unreachable: bool,
}

#[derive(Copy, Clone, Debug)]
pub struct GlobalMeta {
    pub val_type: ValType,
    pub mutable: bool,
}

#[derive(Default)]
pub struct ModuleCtx {
    pub types: Vec<FuncType>,
    pub funcs: Vec<u32>,
    pub globals: Vec<GlobalMeta>,
    pub has_table: bool,
    pub has_memory: bool,
}

#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum ValidationError {
    MalformedBinary,
    InvalidSectionOrder,
    TypeMismatch,
    StackUnderflow,
    UnknownLabel,
    BranchArityMismatch,
    InvalidIfElse,
    TrailingOperands,
    UnknownLocal,
    UnknownGlobal,
    ImmutableGlobal,
    UnknownFunc,
    UnknownType,
    MissingMemory,
    MissingTable,
    InvalidAlignment,
    UnsupportedOpcode,
}

#[derive(Clone, Debug, Default)]
pub struct ValidationStats {
    pub checked_funcs: u32,
    pub checked_ops: u32,
    pub max_opd_depth: u32,
    pub max_ctrl_depth: u32,
    pub polymorphic_pops: u32,
    pub branch_checks: u32,
}
