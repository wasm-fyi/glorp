//! Core Wasm 3.0 type model, module IR, and validation error types.

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum AbstractHeapType {
    Func,
    Extern,
    Any,
    Eq,
    I31,
    Struct,
    Array,
    Exn,
    None,
    NoFunc,
    NoExtern,
    NoExn,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum HeapType {
    Abstract(AbstractHeapType),
    Concrete(u32),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct RefType {
    pub nullable: bool,
    pub heap: HeapType,
}

impl RefType {
    pub const FUNCREF: RefType = RefType {
        nullable: true,
        heap: HeapType::Abstract(AbstractHeapType::Func),
    };
    pub const EXTERNREF: RefType = RefType {
        nullable: true,
        heap: HeapType::Abstract(AbstractHeapType::Extern),
    };
    pub const EXNREF: RefType = RefType {
        nullable: true,
        heap: HeapType::Abstract(AbstractHeapType::Exn),
    };
    pub const ANYREF: RefType = RefType {
        nullable: true,
        heap: HeapType::Abstract(AbstractHeapType::Any),
    };
    pub const EQREF: RefType = RefType {
        nullable: true,
        heap: HeapType::Abstract(AbstractHeapType::Eq),
    };
    pub const I31REF: RefType = RefType {
        nullable: true,
        heap: HeapType::Abstract(AbstractHeapType::I31),
    };
    pub const STRUCTREF: RefType = RefType {
        nullable: true,
        heap: HeapType::Abstract(AbstractHeapType::Struct),
    };
    pub const ARRAYREF: RefType = RefType {
        nullable: true,
        heap: HeapType::Abstract(AbstractHeapType::Array),
    };

    pub fn non_null(heap: HeapType) -> Self {
        Self {
            nullable: false,
            heap,
        }
    }

    pub fn nullable(heap: HeapType) -> Self {
        Self {
            nullable: true,
            heap,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ValType {
    I32,
    I64,
    F32,
    F64,
    V128,
    Ref(RefType),
}

impl ValType {
    pub fn is_defaultable(self) -> bool {
        match self {
            ValType::Ref(rt) => rt.nullable,
            _ => true,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum StorageType {
    I8,
    I16,
    Val(ValType),
}

impl StorageType {
    pub fn unpack(self) -> ValType {
        match self {
            StorageType::I8 | StorageType::I16 => ValType::I32,
            StorageType::Val(v) => v,
        }
    }

    pub fn is_packed(self) -> bool {
        matches!(self, StorageType::I8 | StorageType::I16)
    }

    pub fn is_defaultable(self) -> bool {
        match self {
            StorageType::I8 | StorageType::I16 => true,
            StorageType::Val(v) => v.is_defaultable(),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct FieldType {
    pub storage: StorageType,
    pub mutable: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FuncType {
    pub params: Vec<ValType>,
    pub results: Vec<ValType>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CompositeType {
    Func(FuncType),
    Struct(Vec<FieldType>),
    Array(FieldType),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SubType {
    pub is_final: bool,
    pub supertype: Option<u32>,
    pub composite: CompositeType,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RecGroup {
    pub start_idx: u32,
    pub types: Vec<SubType>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct MemoryType {
    pub memory64: bool,
    pub min: u64,
    pub max: Option<u64>,
}

impl MemoryType {
    pub fn addr_type(self) -> ValType {
        if self.memory64 {
            ValType::I64
        } else {
            ValType::I32
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TableType {
    pub elem_type: RefType,
    pub table64: bool,
    pub min: u64,
    pub max: Option<u64>,
}

impl TableType {
    pub fn addr_type(self) -> ValType {
        if self.table64 {
            ValType::I64
        } else {
            ValType::I32
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct GlobalType {
    pub val_type: ValType,
    pub mutable: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TagType {
    pub func_type_idx: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BlockType {
    Empty,
    Val(ValType),
    FuncType(u32),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CatchClause {
    One { tag: u32, label: u32 },
    OneRef { tag: u32, label: u32 },
    All { label: u32 },
    AllRef { label: u32 },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct MemArg {
    pub align: u32,
    pub memory_idx: u32,
    pub offset: u64,
}

#[derive(Debug, Clone)]
pub struct GlobalDef<'a> {
    pub ty: GlobalType,
    pub init_bytes: &'a [u8],
}

#[derive(Debug, Clone)]
pub struct TableDef<'a> {
    pub ty: TableType,
    pub init_bytes: Option<&'a [u8]>,
}

#[derive(Debug, Clone)]
pub struct ElementDef<'a> {
    pub _flags: u32,
    pub table_idx: u32,
    pub offset_bytes: Option<&'a [u8]>,
    pub elem_type: RefType,
    pub func_indices: Vec<u32>,
    pub init_exprs: Vec<&'a [u8]>,
}

#[derive(Debug, Clone)]
pub struct DataDef<'a> {
    pub passive: bool,
    pub memory_idx: u32,
    pub offset_bytes: Option<&'a [u8]>,
    pub _data: &'a [u8],
}

#[derive(Debug, Clone)]
pub struct ExportDef<'a> {
    pub _name: &'a str,
    pub kind: u8,
    pub index: u32,
}

#[derive(Debug, Clone)]
pub struct FuncBodyDef<'a> {
    pub locals: Vec<(u32, ValType)>,
    pub expr_bytes: &'a [u8],
}

#[derive(Debug, Clone)]
pub struct DecodedModule<'a> {
    pub rec_groups: Vec<RecGroup>,
    pub types: Vec<SubType>,
    pub func_type_indices: Vec<u32>,
    pub imported_funcs: u32,
    pub imported_tables: u32,
    pub imported_memories: u32,
    pub imported_globals: u32,
    pub imported_tags: u32,
    pub tables: Vec<TableDef<'a>>,
    pub memories: Vec<MemoryType>,
    pub tags: Vec<TagType>,
    pub globals: Vec<GlobalDef<'a>>,
    pub exports: Vec<ExportDef<'a>>,
    pub start_func: Option<u32>,
    pub elements: Vec<ElementDef<'a>>,
    pub data_count: Option<u32>,
    pub bodies: Vec<FuncBodyDef<'a>>,
    pub datas: Vec<DataDef<'a>>,
    pub section_count: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ValidationError {
    BadMagicOrVersion,
    UnexpectedEof,
    InvalidLeb128,
    SectionOutOfOrder,
    TrailingBytes,
    InvalidTypeEncoding,
    InvalidRecGroup,
    InvalidSupertype,
    InvalidSubtyping,
    IndexOutOfBounds,
    TypeMismatch,
    StackUnderflow,
    ControlStackError,
    InvalidTryTable,
    InvalidMemoryLimits,
    InvalidAlignment,
    InvalidConstExpr,
    UninitializedLocal,
    InvalidOpcode,
    CountMismatch,
    DuplicateExport,
    InvalidUtf8,
}
