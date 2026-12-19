use bitflags::bitflags;
use rustc_hash::FxHashMap;
use smallvec::SmallVec;

pub const TAG_NULL: u32 = 0;
pub const TAG_INT: u32 = 1;
pub const TAG_FLOAT: u32 = 2;
pub const TAG_BOOL: u32 = 3;
pub const TAG_STR: u32 = 4;
pub const TAG_TABLE: u32 = 5;
pub const TAG_ARRAY: u32 = 6;
pub const TAG_CLASS: u32 = 7;
pub const TAG_INSTANCE: u32 = 8;
pub const TAG_CLOSURE: u32 = 9;
pub const TAG_GENERATOR: u32 = 10;
pub const TAG_WEAKREF: u32 = 11;

bitflags! {
    #[derive(Clone, Copy, PartialEq, Eq)]
    pub struct ObjFlags: u8 {
        const MARKED = 0b0001;
        const ALIVE  = 0b0010;
        const LOCKED = 0b0100;
    }
}

/// 16-byte register slot shared directly between Rust VM and `tail_dispatch.wat`.
#[repr(C)]
#[derive(Clone, Copy, PartialEq, Eq)]
pub struct SqReg {
    pub tag: u32,
    pub pad: u32,
    pub payload: u64,
}

impl SqReg {
    #[inline(always)]
    pub const fn null() -> Self {
        Self { tag: TAG_NULL, pad: 0, payload: 0 }
    }

    #[inline(always)]
    pub const fn int(v: i32) -> Self {
        Self { tag: TAG_INT, pad: 0, payload: (v as i64) as u64 }
    }

    #[inline(always)]
    pub fn float(v: f64) -> Self {
        Self { tag: TAG_FLOAT, pad: 0, payload: v.to_bits() }
    }

    #[inline(always)]
    pub const fn bool_val(b: bool) -> Self {
        Self { tag: TAG_BOOL, pad: 0, payload: if b { 1 } else { 0 } }
    }

    #[inline(always)]
    pub const fn obj(tag: u32, id: u32) -> Self {
        Self { tag, pad: 0, payload: id as u64 }
    }

    #[inline(always)]
    pub fn as_int(self) -> Option<i32> {
        if self.tag == TAG_INT {
            Some((self.payload as i64) as i32)
        } else {
            None
        }
    }

    #[inline(always)]
    pub fn as_float(self) -> Option<f64> {
        if self.tag == TAG_FLOAT {
            Some(f64::from_bits(self.payload))
        } else if self.tag == TAG_INT {
            Some(((self.payload as i64) as i32) as f64)
        } else {
            None
        }
    }

    #[inline(always)]
    pub fn as_id(self) -> u32 {
        self.payload as u32
    }

    #[allow(dead_code)]
    #[inline(always)]
    pub fn is_truthy(self) -> bool {
        match self.tag {
            TAG_NULL => false,
            TAG_BOOL => self.payload != 0,
            TAG_INT => (self.payload as i64) != 0,
            TAG_FLOAT => f64::from_bits(self.payload) != 0.0,
            _ => true,
        }
    }

    #[inline]
    pub fn eq_val(self, other: Self) -> bool {
        if self.tag == other.tag {
            match self.tag {
                TAG_NULL => true,
                TAG_FLOAT => f64::from_bits(self.payload) == f64::from_bits(other.payload),
                _ => self.payload == other.payload,
            }
        } else if (self.tag == TAG_INT || self.tag == TAG_FLOAT)
            && (other.tag == TAG_INT || other.tag == TAG_FLOAT)
        {
            self.as_float() == other.as_float()
        } else {
            false
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Hash)]
pub enum SlotKey {
    Str(u32),
    Int(i32),
}

pub struct SqTable {
    pub slots: FxHashMap<SlotKey, SqReg>,
    pub delegate: Option<u32>,
}

pub struct SqClass {
    pub base: Option<u32>,
    pub members: FxHashMap<u32, SqReg>,
    pub metamethods: FxHashMap<u32, SqReg>,
}

pub struct SqInstance {
    pub class_id: u32,
    pub fields: FxHashMap<u32, SqReg>,
}

pub struct SqClosure {
    pub proto_id: u32,
    pub upvals: SmallVec<[SqReg; 8]>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum GenStatus {
    Suspended,
    Running,
    Dead,
}

pub struct SqGenerator {
    pub status: GenStatus,
    pub closure_id: u32,
    pub pc: u32,
    pub saved_regs: Vec<SqReg>,
    pub yield_out_reg: u8,
}

pub struct SqWeakRef {
    pub target_tag: u32,
    pub target_id: u32,
}

pub enum HeapObject {
    Table(SqTable),
    Array(Vec<SqReg>),
    Class(SqClass),
    Instance(SqInstance),
    Closure(SqClosure),
    Generator(SqGenerator),
    WeakRef(SqWeakRef),
}

pub struct HeapSlot {
    pub flags: ObjFlags,
    pub obj: Option<HeapObject>,
}
