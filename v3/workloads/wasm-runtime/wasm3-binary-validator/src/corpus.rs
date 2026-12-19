//! Procedural Wasm 3.0 Binary Module Corpus Generator (using `wasm-encoder`).
//!
//! Synthesizes 48 realistic valid & invalid Wasm 3.0 binary modules exercising:
//!   - Iso-recursive `rec` groups, `sub`/`sub final`, isomorphic `rec` dedup
//!   - `try_table` (`catch`, `catch_ref`, `catch_all`, `catch_all_ref`, `throw`, `throw_ref`)
//!   - `memory64` + `multi-memory` (32-bit & 64-bit memories, cross-memory bulk ops)
//!   - Typed funcrefs (`call_ref`, `br_on_null`) & tail calls (`return_call`, `return_call_indirect`, `return_call_ref`)
//!   - `0xFD` Relaxed-SIMD (`0x100..=0x113`) & extended constant expressions
//!   - 16 targeted negative/malformed modules to verify strict rejection parity

use wasm_encoder::{
    ArrayType, BlockType, Catch, CodeSection, CompositeInnerType, CompositeType, ConstExpr,
    DataCountSection, DataSection, ElementSection, Elements, ExportKind, ExportSection, FieldType,
    FuncType, Function, FunctionSection, GlobalSection, GlobalType, HeapType, Instruction as Ins,
    MemArg, MemArgTarget, MemorySection, MemoryType, Module, RefType, StorageType, StructType,
    SubType, TableSection, TableType, TagKind, TagSection, TagType, TypeSection, ValType,
};

fn mem_arg(offset: u64, align: u32, memory_index: u32) -> MemArg {
    MemArg {
        offset,
        align,
        target: MemArgTarget::Memory(memory_index),
        ordering: None,
    }
}

#[derive(Debug, Clone)]
pub struct TestCase {
    pub kind_tag: u32,
    pub expect_valid: bool,
    pub expect_wasm2_reject: bool,
    pub bytes: Vec<u8>,
}

fn comp(inner: CompositeInnerType) -> CompositeType {
    CompositeType {
        inner,
        shared: false,
        descriptor: None,
        describes: None,
    }
}

fn sub_open(supertype_idx: Option<u32>, inner: CompositeInnerType) -> SubType {
    SubType {
        is_final: false,
        supertype_idxs: supertype_idx.into_iter().collect(),
        composite_type: comp(inner),
    }
}

fn sub_final(supertype_idx: Option<u32>, inner: CompositeInnerType) -> SubType {
    SubType {
        is_final: true,
        supertype_idxs: supertype_idx.into_iter().collect(),
        composite_type: comp(inner),
    }
}

fn field(storage: StorageType, mutable: bool) -> FieldType {
    FieldType {
        element_type: storage,
        mutable,
    }
}

fn ref_concrete(idx: u32, nullable: bool) -> ValType {
    ValType::Ref(RefType {
        nullable,
        heap_type: HeapType::Concrete(idx),
    })
}

/// 1. GC `rec`-group hierarchy + isomorphic duplicate `rec` group (tests dedup!)
fn build_gc_rec_module(variant: u32) -> Vec<u8> {
    let mut m = Module::new();
    let mut types = TypeSection::new();

    // Rec group 0 (indices 0..=4): mutually recursive base node, leaf, branch, array, eval fn
    // 0: $node = (sub (struct (field i32) (field (mut i32)) (field (mut i8))))
    // 1: $leaf = (sub final 0 (struct (field i32) (field (mut i32)) (field (mut i8)) (field (ref i31))))
    // 2: $branch = (sub final 0 (struct (field i32) (field (mut i32)) (field (mut i8)) (field (ref null 0)) (field (ref null 3))))
    // 3: $node_arr = (sub final (array (mut (ref null 0))))
    // 4: $eval_fn = (sub final (func (param (ref 0) i32) (result i32)))
    let base_fields = vec![
        field(StorageType::Val(ValType::I32), false),
        field(StorageType::Val(ValType::I32), true),
        field(StorageType::I8, true),
    ];
    let mut leaf_fields = base_fields.clone();
    leaf_fields.push(field(
        StorageType::Val(ValType::Ref(RefType {
            nullable: false,
            heap_type: HeapType::I31,
        })),
        false,
    ));
    let mut branch_fields = base_fields.clone();
    branch_fields.push(field(StorageType::Val(ref_concrete(0, true)), false));
    branch_fields.push(field(StorageType::Val(ref_concrete(3, true)), false));

    let rg0 = vec![
        sub_open(
            None,
            CompositeInnerType::Struct(StructType {
                fields: base_fields.clone().into_boxed_slice(),
            }),
        ),
        sub_final(
            Some(0),
            CompositeInnerType::Struct(StructType {
                fields: leaf_fields.into_boxed_slice(),
            }),
        ),
        sub_final(
            Some(0),
            CompositeInnerType::Struct(StructType {
                fields: branch_fields.into_boxed_slice(),
            }),
        ),
        sub_final(
            None,
            CompositeInnerType::Array(ArrayType(field(
                StorageType::Val(ref_concrete(0, true)),
                true,
            ))),
        ),
        sub_final(
            None,
            CompositeInnerType::Func(FuncType::new(
                [ref_concrete(0, false), ValType::I32],
                [ValType::I32],
            )),
        ),
    ];
    types.ty().rec(rg0);

    // Rec group 1 (indices 5..=9): ISOMORPHIC duplicate of Rec group 0!
    // Canonicalizer must merge this with Rec group 0 (testing iso-recursive dedup!)
    let mut leaf_fields2 = base_fields.clone();
    leaf_fields2.push(field(
        StorageType::Val(ValType::Ref(RefType {
            nullable: false,
            heap_type: HeapType::I31,
        })),
        false,
    ));
    let mut branch_fields2 = base_fields.clone();
    branch_fields2.push(field(StorageType::Val(ref_concrete(5, true)), false));
    branch_fields2.push(field(StorageType::Val(ref_concrete(8, true)), false));
    let rg1 = vec![
        sub_open(
            None,
            CompositeInnerType::Struct(StructType {
                fields: base_fields.into_boxed_slice(),
            }),
        ),
        sub_final(
            Some(5),
            CompositeInnerType::Struct(StructType {
                fields: leaf_fields2.into_boxed_slice(),
            }),
        ),
        sub_final(
            Some(5),
            CompositeInnerType::Struct(StructType {
                fields: branch_fields2.into_boxed_slice(),
            }),
        ),
        sub_final(
            None,
            CompositeInnerType::Array(ArrayType(field(
                StorageType::Val(ref_concrete(5, true)),
                true,
            ))),
        ),
        sub_final(
            None,
            CompositeInnerType::Func(FuncType::new(
                [ref_concrete(5, false), ValType::I32],
                [ValType::I32],
            )),
        ),
    ];
    types.ty().rec(rg1);

    // Type 10: () -> i32 entry
    types.ty().function([], [ValType::I32]);
    m.section(&types);

    let mut funcs = FunctionSection::new();
    let num_helpers = 4 + (variant % 4);
    for i in 0..num_helpers {
        funcs.function(if i % 2 == 0 { 4 } else { 9 });
    }
    funcs.function(10); // entry
    m.section(&funcs);

    let mut exports = ExportSection::new();
    exports.export("run", ExportKind::Func, num_helpers);
    m.section(&exports);

    let mut code = CodeSection::new();
    for i in 0..num_helpers {
        let base_t = if i % 2 == 0 { 0 } else { 5 };
        let leaf_t = base_t + 1;
        let arr_t = base_t + 3;
        let mut f = Function::new([(1, ref_concrete(arr_t, true)), (1, ValType::I32)]);
        // local 0 = (ref base_t), local 1 = i32, local 2 = (ref null arr_t), local 3 = i32
        f.instruction(&Ins::LocalGet(0));
        f.instruction(&Ins::StructGet {
            struct_type_index: base_t,
            field_index: 0,
        });
        f.instruction(&Ins::LocalGet(0));
        f.instruction(&Ins::StructGetS {
            struct_type_index: base_t,
            field_index: 2,
        });
        f.instruction(&Ins::I32Add);
        f.instruction(&Ins::LocalSet(3));

        // Update mutable field 1
        f.instruction(&Ins::LocalGet(0));
        f.instruction(&Ins::LocalGet(3));
        f.instruction(&Ins::LocalGet(1));
        f.instruction(&Ins::I32Xor);
        f.instruction(&Ins::StructSet {
            struct_type_index: base_t,
            field_index: 1,
        });

        // Test & cast to leaf_t
        f.instruction(&Ins::LocalGet(0));
        f.instruction(&Ins::RefTestNonNull(HeapType::Concrete(leaf_t)));
        f.instruction(&Ins::If(BlockType::Result(ValType::I32)));
        f.instruction(&Ins::LocalGet(0));
        f.instruction(&Ins::RefCastNonNull(HeapType::Concrete(leaf_t)));
        f.instruction(&Ins::StructGet {
            struct_type_index: leaf_t,
            field_index: 3,
        });
        f.instruction(&Ins::I31GetS);
        f.instruction(&Ins::Else);
        f.instruction(&Ins::LocalGet(3));
        f.instruction(&Ins::End);

        // Allocate small GC array & query array.len
        f.instruction(&Ins::RefNull(HeapType::Concrete(base_t)));
        f.instruction(&Ins::I32Const(4 + (i as i32)));
        f.instruction(&Ins::ArrayNew(arr_t));
        f.instruction(&Ins::LocalTee(2));
        f.instruction(&Ins::ArrayLen);
        f.instruction(&Ins::I32Add);
        f.instruction(&Ins::End);
        code.function(&f);
    }

    // Entry function: constructs leaf (type 1) and passes it to BOTH type 4 and type 9
    // (succeeds ONLY because rec groups 0 and 1 are canonically identical!)
    let mut entry = Function::new([(1, ref_concrete(1, true))]);
    entry.instruction(&Ins::I32Const(10 + (variant as i32)));
    entry.instruction(&Ins::I32Const(20));
    entry.instruction(&Ins::I32Const(7));
    entry.instruction(&Ins::I32Const(99));
    entry.instruction(&Ins::RefI31);
    entry.instruction(&Ins::StructNew(1));
    entry.instruction(&Ins::LocalTee(0));
    entry.instruction(&Ins::RefAsNonNull);
    entry.instruction(&Ins::I32Const(3));
    entry.instruction(&Ins::Call(0));
    // Also call helper 1 (which expects type 5 from isomorphic rec group 1!)
    entry.instruction(&Ins::LocalGet(0));
    entry.instruction(&Ins::RefAsNonNull);
    entry.instruction(&Ins::I32Const(5));
    entry.instruction(&Ins::Call(1));
    entry.instruction(&Ins::I32Add);
    entry.instruction(&Ins::End);
    code.function(&entry);

    m.section(&code);
    m.finish()
}

/// 2. `try_table` exception handling module with all 4 catch kinds + `throw` + `throw_ref`
fn build_try_table_module(variant: u32) -> Vec<u8> {
    let mut m = Module::new();
    let mut types = TypeSection::new();
    // 0: tag_a (i32, i64) -> ()
    types.ty().function([ValType::I32, ValType::I64], []);
    // 1: tag_b (i32) -> ()
    types.ty().function([ValType::I32], []);
    // 2: tag_empty () -> ()
    types.ty().function([], []);
    // 3: helper (i32) -> i32
    types.ty().function([ValType::I32], [ValType::I32]);
    // 4: block_pair () -> (i32, i64)
    types.ty().function([], [ValType::I32, ValType::I64]);
    // 5: block_ref () -> (i32, exnref)
    types.ty().function([], [ValType::I32, ValType::EXNREF]);
    // 6: block_exn () -> (exnref)
    types.ty().function([], [ValType::EXNREF]);
    m.section(&types);

    let mut funcs = FunctionSection::new();
    let count = 3 + (variant % 3);
    for _ in 0..count {
        funcs.function(3);
    }
    m.section(&funcs);

    let mut tags = TagSection::new();
    tags.tag(TagType {
        kind: TagKind::Exception,
        func_type_idx: 0,
    });
    tags.tag(TagType {
        kind: TagKind::Exception,
        func_type_idx: 1,
    });
    tags.tag(TagType {
        kind: TagKind::Exception,
        func_type_idx: 2,
    });
    m.section(&tags);

    let mut exports = ExportSection::new();
    exports.export("run", ExportKind::Func, 0);
    m.section(&exports);

    let mut code = CodeSection::new();
    for i in 0..count {
        let mut f = Function::new([(1, ValType::I32), (1, ValType::I64), (1, ValType::EXNREF)]);
        // Outer catch_all_ref block -> (exnref)
        f.instruction(&Ins::Block(BlockType::FunctionType(6)));
        f.instruction(&Ins::TryTable(
            BlockType::Empty,
            vec![Catch::AllRef { label: 0 }].into(),
        ));
        // Middle catch_ref block -> (i32, exnref)
        f.instruction(&Ins::Block(BlockType::FunctionType(5)));
        // Inner catch block -> (i32, i64)
        f.instruction(&Ins::Block(BlockType::FunctionType(4)));
        f.instruction(&Ins::TryTable(
            BlockType::Empty,
            vec![
                Catch::One { tag: 0, label: 0 },
                Catch::OneRef { tag: 1, label: 1 },
            ]
            .into(),
        ));
        // Conditionally throw tag 0, tag 1, or tag 2
        f.instruction(&Ins::LocalGet(0));
        f.instruction(&Ins::I32Const(3));
        f.instruction(&Ins::I32RemU);
        f.instruction(&Ins::I32Eqz);
        f.instruction(&Ins::If(BlockType::Empty));
        f.instruction(&Ins::I32Const(100 + (i as i32)));
        f.instruction(&Ins::I64Const(200 + (variant as i64)));
        f.instruction(&Ins::Throw(0));
        f.instruction(&Ins::Else);
        f.instruction(&Ins::I32Const(42));
        f.instruction(&Ins::Throw(1));
        f.instruction(&Ins::End);
        f.instruction(&Ins::End); // end inner try_table
        f.instruction(&Ins::I32Const(0));
        f.instruction(&Ins::I64Const(0));
        f.instruction(&Ins::End); // end block_pair (i32, i64)
        f.instruction(&Ins::LocalSet(2));
        f.instruction(&Ins::LocalSet(1));
        f.instruction(&Ins::LocalGet(1));
        f.instruction(&Ins::LocalGet(2));
        f.instruction(&Ins::I32WrapI64);
        f.instruction(&Ins::I32Add);
        f.instruction(&Ins::Return);
        f.instruction(&Ins::End); // end block_ref (i32, exnref)
        f.instruction(&Ins::LocalSet(3));
        f.instruction(&Ins::LocalSet(1));
        // Re-throw via throw_ref into outer Catch::AllRef!
        f.instruction(&Ins::LocalGet(3));
        f.instruction(&Ins::ThrowRef);
        f.instruction(&Ins::End); // end outer try_table
        f.instruction(&Ins::I32Const(9));
        f.instruction(&Ins::Return);
        f.instruction(&Ins::End); // end block_exn (exnref)
        f.instruction(&Ins::Drop);
        f.instruction(&Ins::LocalGet(1));
        f.instruction(&Ins::I32Const(7));
        f.instruction(&Ins::I32Add);
        f.instruction(&Ins::End);
        code.function(&f);
    }
    m.section(&code);
    m.finish()
}

/// 3. `memory64` + `multi-memory` module (3 memories, cross-memory bulk copy, mem64 loads/stores)
fn build_mem64_multimem_module(variant: u32) -> Vec<u8> {
    let mut m = Module::new();
    let mut types = TypeSection::new();
    types
        .ty()
        .function([ValType::I64, ValType::I32], [ValType::I64]);
    m.section(&types);

    let mut funcs = FunctionSection::new();
    let nfuncs = 3 + (variant % 4);
    for _ in 0..nfuncs {
        funcs.function(0);
    }
    m.section(&funcs);

    let mut mems = MemorySection::new();
    // mem 0: 32-bit
    mems.memory(MemoryType {
        minimum: 1,
        maximum: Some(4),
        memory64: false,
        shared: false,
        page_size_log2: None,
    });
    // mem 1: 64-bit
    mems.memory(MemoryType {
        minimum: 2,
        maximum: Some(16),
        memory64: true,
        shared: false,
        page_size_log2: None,
    });
    // mem 2: 64-bit
    mems.memory(MemoryType {
        minimum: 1,
        maximum: Some(8),
        memory64: true,
        shared: false,
        page_size_log2: None,
    });
    m.section(&mems);

    let mut exports = ExportSection::new();
    exports.export("run", ExportKind::Func, 0);
    m.section(&exports);

    // DataCount section (required for memory.init!)
    m.section(&DataCountSection { count: 3 });

    let mut code = CodeSection::new();
    for i in 0..nfuncs {
        let mut f = Function::new([(1, ValType::I64)]);
        // Store to mem 0 (i32 addr)
        f.instruction(&Ins::LocalGet(1));
        f.instruction(&Ins::I32Const(0x1234 + (i as i32)));
        f.instruction(&Ins::I32Store(mem_arg(0, 2, 0)));
        // Store to mem 1 (i64 addr, memory64!)
        f.instruction(&Ins::LocalGet(0));
        f.instruction(&Ins::I64Const(0xDEAD_BEEF + (variant as i64)));
        f.instruction(&Ins::I64Store(mem_arg(16, 3, 1)));
        // Cross-memory copy: mem 1 (64-bit) -> mem 0 (32-bit) uses i32 length!
        f.instruction(&Ins::I32Const(64));
        f.instruction(&Ins::LocalGet(0));
        f.instruction(&Ins::I32Const(16));
        f.instruction(&Ins::MemoryCopy {
            src_mem: 1,
            dst_mem: 0,
        });
        // Cross-memory copy: mem 1 (64-bit) -> mem 2 (64-bit) uses i64 length!
        f.instruction(&Ins::I64Const(128));
        f.instruction(&Ins::LocalGet(0));
        f.instruction(&Ins::I64Const(32));
        f.instruction(&Ins::MemoryCopy {
            src_mem: 1,
            dst_mem: 2,
        });
        // memory.fill on mem 2 (64-bit)
        f.instruction(&Ins::I64Const(256));
        f.instruction(&Ins::I32Const(0xAA));
        f.instruction(&Ins::I64Const(64));
        f.instruction(&Ins::MemoryFill(2));
        // memory.init passive data 2 into mem 1 (64-bit dst, i32 src/len)
        f.instruction(&Ins::I64Const(512));
        f.instruction(&Ins::I32Const(0));
        f.instruction(&Ins::I32Const(4));
        f.instruction(&Ins::MemoryInit {
            mem: 1,
            data_index: 2,
        });
        // Load from mem 2 (64-bit) + memory.size(1)
        f.instruction(&Ins::I64Const(128));
        f.instruction(&Ins::I64Load(mem_arg(0, 3, 2)));
        f.instruction(&Ins::MemorySize(1));
        f.instruction(&Ins::I64Add);
        f.instruction(&Ins::End);
        code.function(&f);
    }
    m.section(&code);

    let mut data = DataSection::new();
    // Active segment on mem 0 (i32 extended-const offset)
    data.active(
        0,
        &ConstExpr::extended([Ins::I32Const(16), Ins::I32Const(4), Ins::I32Mul]),
        [1u8, 2, 3, 4],
    );
    // Active segment on mem 1 (i64 extended-const offset for memory64!)
    data.active(
        1,
        &ConstExpr::extended([Ins::I64Const(64), Ins::I64Const(8), Ins::I64Add]),
        [5u8, 6, 7, 8],
    );
    // Passive segment 2
    data.passive([9u8, 10, 11, 12]);
    m.section(&data);
    m.finish()
}

/// 4. Tail-call + typed function reference module (`call_ref`, `return_call`, `return_call_indirect`, `return_call_ref`)
fn build_tailcall_funcref_module(variant: u32) -> Vec<u8> {
    let mut m = Module::new();
    let mut types = TypeSection::new();
    // 0: (i32, i32) -> i32
    types.ty().function([ValType::I32, ValType::I32], [ValType::I32]);
    // 1: (i32, (ref null 0)) -> i32
    types
        .ty()
        .function([ValType::I32, ref_concrete(0, true)], [ValType::I32]);
    m.section(&types);

    let mut funcs = FunctionSection::new();
    funcs.function(0); // f0
    funcs.function(0); // f1
    funcs.function(0); // f2
    funcs.function(1); // f3 (dispatcher using br_on_null + call_ref + return_call_ref)
    m.section(&funcs);

    let mut tables = TableSection::new();
    tables.table(TableType {
        element_type: RefType {
            nullable: true,
            heap_type: HeapType::Concrete(0),
        },
        minimum: 4,
        maximum: Some(8),
        table64: false,
        shared: false,
    });
    m.section(&tables);

    let mut exports = ExportSection::new();
    exports.export("dispatch", ExportKind::Func, 3);
    m.section(&exports);

    let mut elems = ElementSection::new();
    elems.active(
        Some(0),
        &ConstExpr::i32_const(0),
        Elements::Expressions(
            RefType {
                nullable: true,
                heap_type: HeapType::Concrete(0),
            },
            vec![
                ConstExpr::ref_func(0),
                ConstExpr::ref_func(1),
                ConstExpr::ref_func(2),
            ]
            .into(),
        ),
    );
    m.section(&elems);

    let mut code = CodeSection::new();
    // f0: direct return_call to f1
    {
        let mut f = Function::new([]);
        f.instruction(&Ins::LocalGet(0));
        f.instruction(&Ins::I32Eqz);
        f.instruction(&Ins::If(BlockType::Empty));
        f.instruction(&Ins::LocalGet(1));
        f.instruction(&Ins::Return);
        f.instruction(&Ins::End);
        f.instruction(&Ins::LocalGet(0));
        f.instruction(&Ins::I32Const(1));
        f.instruction(&Ins::I32Sub);
        f.instruction(&Ins::LocalGet(1));
        f.instruction(&Ins::I32Const(3 + (variant as i32)));
        f.instruction(&Ins::I32Add);
        f.instruction(&Ins::ReturnCall(1));
        f.instruction(&Ins::End);
        code.function(&f);
    }
    // f1: return_call_indirect through typed funcref table 0
    {
        let mut f = Function::new([]);
        f.instruction(&Ins::LocalGet(0));
        f.instruction(&Ins::LocalGet(1));
        f.instruction(&Ins::I32Const(2));
        f.instruction(&Ins::ReturnCallIndirect {
            type_index: 0,
            table_index: 0,
        });
        f.instruction(&Ins::End);
        code.function(&f);
    }
    // f2: table.get -> return_call_ref
    {
        let mut f = Function::new([]);
        f.instruction(&Ins::LocalGet(0));
        f.instruction(&Ins::LocalGet(1));
        f.instruction(&Ins::I32Const(0));
        f.instruction(&Ins::TableGet(0));
        f.instruction(&Ins::ReturnCallRef(0));
        f.instruction(&Ins::End);
        code.function(&f);
    }
    // f3: br_on_null + call_ref + return_call_ref
    {
        let mut f = Function::new([]);
        f.instruction(&Ins::Block(BlockType::Empty));
        f.instruction(&Ins::LocalGet(1));
        f.instruction(&Ins::BrOnNull(0));
        f.instruction(&Ins::Drop);
        f.instruction(&Ins::LocalGet(0));
        f.instruction(&Ins::I32Const(1));
        f.instruction(&Ins::LocalGet(1));
        f.instruction(&Ins::RefAsNonNull);
        f.instruction(&Ins::CallRef(0));
        f.instruction(&Ins::I32Const(7));
        f.instruction(&Ins::RefFunc(0));
        f.instruction(&Ins::ReturnCallRef(0));
        f.instruction(&Ins::End);
        f.instruction(&Ins::LocalGet(0));
        f.instruction(&Ins::End);
        code.function(&f);
    }
    m.section(&code);
    m.finish()
}

/// 5. Relaxed-SIMD (`0xFD 0x100..=0x113`) + Extended-Const module
fn build_relaxed_simd_module(variant: u32) -> Vec<u8> {
    let mut m = Module::new();
    let mut types = TypeSection::new();
    types.ty().function([ValType::V128, ValType::V128], [ValType::I32]);
    m.section(&types);

    let mut funcs = FunctionSection::new();
    let count = 3 + (variant % 3);
    for _ in 0..count {
        funcs.function(0);
    }
    m.section(&funcs);

    let mut mems = MemorySection::new();
    mems.memory(MemoryType {
        minimum: 1,
        maximum: Some(2),
        memory64: false,
        shared: false,
        page_size_log2: None,
    });
    m.section(&mems);

    let mut globals = GlobalSection::new();
    // Immutable base global
    globals.global(
        GlobalType {
            val_type: ValType::I32,
            mutable: false,
            shared: false,
        },
        &ConstExpr::i32_const(64),
    );
    // Extended-const globals referencing previous immutable global + add/sub/mul
    globals.global(
        GlobalType {
            val_type: ValType::I32,
            mutable: false,
            shared: false,
        },
        &ConstExpr::extended([
            Ins::GlobalGet(0),
            Ins::I32Const(16 + (variant as i32)),
            Ins::I32Mul,
            Ins::I32Const(32),
            Ins::I32Add,
        ]),
    );
    globals.global(
        GlobalType {
            val_type: ValType::I64,
            mutable: false,
            shared: false,
        },
        &ConstExpr::extended([
            Ins::I64Const(0x10000),
            Ins::I64Const(0x1b3),
            Ins::I64Sub,
            Ins::I64Const(3),
            Ins::I64Mul,
        ]),
    );
    m.section(&globals);

    let mut exports = ExportSection::new();
    exports.export("simd_kernel", ExportKind::Func, 0);
    m.section(&exports);

    let mut code = CodeSection::new();
    for i in 0..count {
        let mut f = Function::new([(2, ValType::V128)]);
        // i8x16.relaxed_swizzle
        f.instruction(&Ins::LocalGet(0));
        f.instruction(&Ins::LocalGet(1));
        f.instruction(&Ins::I8x16RelaxedSwizzle);
        f.instruction(&Ins::LocalSet(2));

        // i8x16.relaxed_laneselect + i32x4.relaxed_dot_i8x16_i7x16_add_s
        f.instruction(&Ins::LocalGet(2));
        f.instruction(&Ins::LocalGet(0));
        f.instruction(&Ins::LocalGet(1));
        f.instruction(&Ins::I8x16RelaxedLaneselect);
        f.instruction(&Ins::LocalGet(1));
        f.instruction(&Ins::V128Const((i as i128) + 1));
        f.instruction(&Ins::I32x4RelaxedDotI8x16I7x16AddS);
        f.instruction(&Ins::LocalSet(3));

        // f32x4.relaxed_madd + f32x4.relaxed_nmadd + f32x4.relaxed_min + i32x4.relaxed_trunc_f32x4_s
        f.instruction(&Ins::LocalGet(0));
        f.instruction(&Ins::LocalGet(1));
        f.instruction(&Ins::LocalGet(2));
        f.instruction(&Ins::F32x4RelaxedMadd);
        f.instruction(&Ins::LocalGet(0));
        f.instruction(&Ins::LocalGet(1));
        f.instruction(&Ins::F32x4RelaxedMin);
        f.instruction(&Ins::LocalGet(2));
        f.instruction(&Ins::F32x4RelaxedNmadd);
        f.instruction(&Ins::I32x4RelaxedTruncF32x4S);

        // Combine with i16x8.relaxed_q15mulr_s and i16x8.relaxed_dot_i8x16_i7x16_s
        f.instruction(&Ins::LocalGet(3));
        f.instruction(&Ins::I16x8RelaxedQ15mulrS);
        f.instruction(&Ins::LocalGet(0));
        f.instruction(&Ins::I16x8RelaxedDotI8x16I7x16S);
        f.instruction(&Ins::LocalGet(3));
        f.instruction(&Ins::I32x4Add);
        f.instruction(&Ins::I32x4ExtractLane(0));
        f.instruction(&Ins::GlobalGet(1));
        f.instruction(&Ins::I32Add);
        f.instruction(&Ins::End);
        code.function(&f);
    }
    m.section(&code);
    m.finish()
}

/// 6. Kitchen-Sink Mega Wasm 3.0 module combining ALL 8 features with 16+ functions
fn build_kitchen_sink_module(variant: u32) -> Vec<u8> {
    let mut m = Module::new();
    let mut types = TypeSection::new();

    // Rec group (0..=4): struct hierarchy + array + typed worker fn + exn tag fn
    let rg = vec![
        sub_open(
            None,
            CompositeInnerType::Struct(StructType {
                fields: vec![
                    field(StorageType::Val(ValType::I32), false),
                    field(StorageType::Val(ValType::I64), true),
                ]
                .into_boxed_slice(),
            }),
        ),
        sub_final(
            Some(0),
            CompositeInnerType::Struct(StructType {
                fields: vec![
                    field(StorageType::Val(ValType::I32), false),
                    field(StorageType::Val(ValType::I64), true),
                    field(StorageType::Val(ValType::V128), true),
                ]
                .into_boxed_slice(),
            }),
        ),
        sub_final(
            None,
            CompositeInnerType::Array(ArrayType(field(
                StorageType::Val(ref_concrete(0, true)),
                true,
            ))),
        ),
        sub_final(
            None,
            CompositeInnerType::Func(FuncType::new(
                [ref_concrete(0, false), ValType::I64],
                [ValType::I64],
            )),
        ),
        sub_final(
            None,
            CompositeInnerType::Func(FuncType::new([ValType::I32], [])),
        ),
    ];
    types.ty().rec(rg);
    // 5: () -> i64
    types.ty().function([], [ValType::I64]);
    m.section(&types);

    let mut funcs = FunctionSection::new();
    let nworkers = 12 + (variant % 5);
    for _ in 0..nworkers {
        funcs.function(3);
    }
    funcs.function(5); // entry
    m.section(&funcs);

    let mut tables = TableSection::new();
    tables.table(TableType {
        element_type: RefType {
            nullable: true,
            heap_type: HeapType::Concrete(3),
        },
        minimum: 16,
        maximum: Some(32),
        table64: false,
        shared: false,
    });
    m.section(&tables);

    let mut mems = MemorySection::new();
    mems.memory(MemoryType {
        minimum: 1,
        maximum: Some(4),
        memory64: false,
        shared: false,
        page_size_log2: None,
    });
    mems.memory(MemoryType {
        minimum: 2,
        maximum: Some(16),
        memory64: true,
        shared: false,
        page_size_log2: None,
    });
    m.section(&mems);

    let mut tags = TagSection::new();
    tags.tag(TagType {
        kind: TagKind::Exception,
        func_type_idx: 4,
    });
    m.section(&tags);

    let mut globals = GlobalSection::new();
    globals.global(
        GlobalType {
            val_type: ValType::I64,
            mutable: false,
            shared: false,
        },
        &ConstExpr::extended([
            Ins::I64Const(1024),
            Ins::I64Const(16 + (variant as i64)),
            Ins::I64Mul,
        ]),
    );
    m.section(&globals);

    let mut exports = ExportSection::new();
    exports.export("main", ExportKind::Func, nworkers);
    m.section(&exports);

    let mut elems = ElementSection::new();
    let init_exprs: Vec<ConstExpr> = (0..nworkers).map(ConstExpr::ref_func).collect();
    elems.active(
        Some(0),
        &ConstExpr::i32_const(0),
        Elements::Expressions(
            RefType {
                nullable: true,
                heap_type: HeapType::Concrete(3),
            },
            init_exprs.into(),
        ),
    );
    m.section(&elems);

    let mut code = CodeSection::new();
    for i in 0..nworkers {
        let mut f = Function::new([(1, ValType::V128)]);
        // try_table catching tag 0
        f.instruction(&Ins::Block(BlockType::Result(ValType::I32)));
        f.instruction(&Ins::TryTable(
            BlockType::Empty,
            vec![Catch::One { tag: 0, label: 0 }].into(),
        ));
        // Load v128 from memory 1 (memory64) and run relaxed-SIMD dot
        f.instruction(&Ins::LocalGet(1));
        f.instruction(&Ins::V128Load(mem_arg(0, 4, 1)));
        f.instruction(&Ins::LocalTee(2));
        f.instruction(&Ins::LocalGet(2));
        f.instruction(&Ins::V128Const(0x0102_0304));
        f.instruction(&Ins::I32x4RelaxedDotI8x16I7x16AddS);
        f.instruction(&Ins::I32x4ExtractLane(0));
        f.instruction(&Ins::I32Eqz);
        f.instruction(&Ins::If(BlockType::Empty));
        f.instruction(&Ins::I32Const(i as i32));
        f.instruction(&Ins::Throw(0));
        f.instruction(&Ins::End);
        f.instruction(&Ins::I32Const(1));
        f.instruction(&Ins::Br(1));
        f.instruction(&Ins::End); // end try_table
        f.instruction(&Ins::Unreachable);
        f.instruction(&Ins::End); // end block -> i32

        // Mix into GC struct field 1 and tail-call next worker or return
        f.instruction(&Ins::I64ExtendI32U);
        f.instruction(&Ins::LocalGet(0));
        f.instruction(&Ins::StructGet {
            struct_type_index: 0,
            field_index: 1,
        });
        f.instruction(&Ins::I64Add);
        if i + 1 < nworkers {
            // Tail call next worker via return_call_ref!
            let next = i + 1;
            f.instruction(&Ins::Drop);
            f.instruction(&Ins::LocalGet(0));
            f.instruction(&Ins::LocalGet(1));
            f.instruction(&Ins::I32Const(next as i32));
            f.instruction(&Ins::TableGet(0));
            f.instruction(&Ins::ReturnCallRef(3));
        }
        f.instruction(&Ins::End);
        code.function(&f);
    }

    // Entry function
    let mut entry = Function::new([]);
    entry.instruction(&Ins::I32Const(7));
    entry.instruction(&Ins::GlobalGet(0));
    entry.instruction(&Ins::V128Const(0x1122_3344));
    entry.instruction(&Ins::StructNew(1));
    entry.instruction(&Ins::I64Const(64));
    entry.instruction(&Ins::Call(0));
    entry.instruction(&Ins::End);
    code.function(&entry);

    m.section(&code);
    m.finish()
}

// ============================================================================
// 16 Targeted Negative / Invalid Wasm 3.0 Modules (must be rejected by BOTH
// our custom validator AND `wasmparser::Validator::WASM3`!)
// ============================================================================
fn build_invalid_cases() -> Vec<TestCase> {
    let mut out = Vec::with_capacity(16);

    // Invalid 1: Subtyping a `final` supertype
    {
        let mut m = Module::new();
        let mut t = TypeSection::new();
        t.ty().rec([
            sub_final(
                None,
                CompositeInnerType::Struct(StructType {
                    fields: vec![field(StorageType::Val(ValType::I32), false)].into_boxed_slice(),
                }),
            ),
            sub_final(
                Some(0),
                CompositeInnerType::Struct(StructType {
                    fields: vec![
                        field(StorageType::Val(ValType::I32), false),
                        field(StorageType::Val(ValType::I64), false),
                    ]
                    .into_boxed_slice(),
                }),
            ),
        ]);
        m.section(&t);
        out.push(TestCase {
            kind_tag: 101,
            expect_valid: false,
            expect_wasm2_reject: true,
            bytes: m.finish(),
        });
    }

    // Invalid 2: Struct subtype narrower than supertype
    {
        let mut m = Module::new();
        let mut t = TypeSection::new();
        t.ty().rec([
            sub_open(
                None,
                CompositeInnerType::Struct(StructType {
                    fields: vec![
                        field(StorageType::Val(ValType::I32), false),
                        field(StorageType::Val(ValType::I64), false),
                    ]
                    .into_boxed_slice(),
                }),
            ),
            sub_final(
                Some(0),
                CompositeInnerType::Struct(StructType {
                    fields: vec![field(StorageType::Val(ValType::I32), false)].into_boxed_slice(),
                }),
            ),
        ]);
        m.section(&t);
        out.push(TestCase {
            kind_tag: 102,
            expect_valid: false,
            expect_wasm2_reject: true,
            bytes: m.finish(),
        });
    }

    // Invalid 3: Mutable field invariance violation (mutable anyref vs mutable i31ref)
    {
        let mut m = Module::new();
        let mut t = TypeSection::new();
        t.ty().rec([
            sub_open(
                None,
                CompositeInnerType::Struct(StructType {
                    fields: vec![field(
                        StorageType::Val(ValType::Ref(RefType::ANYREF)),
                        true,
                    )]
                    .into_boxed_slice(),
                }),
            ),
            sub_final(
                Some(0),
                CompositeInnerType::Struct(StructType {
                    fields: vec![field(
                        StorageType::Val(ValType::Ref(RefType::I31REF)),
                        true,
                    )]
                    .into_boxed_slice(),
                }),
            ),
        ]);
        m.section(&t);
        out.push(TestCase {
            kind_tag: 103,
            expect_valid: false,
            expect_wasm2_reject: true,
            bytes: m.finish(),
        });
    }

    // Invalid 4: Forward supertype index inside rec group
    {
        let mut m = Module::new();
        let mut t = TypeSection::new();
        t.ty().rec([
            sub_final(
                Some(1),
                CompositeInnerType::Struct(StructType {
                    fields: vec![].into_boxed_slice(),
                }),
            ),
            sub_open(
                None,
                CompositeInnerType::Struct(StructType {
                    fields: vec![].into_boxed_slice(),
                }),
            ),
        ]);
        m.section(&t);
        out.push(TestCase {
            kind_tag: 104,
            expect_valid: false,
            expect_wasm2_reject: true,
            bytes: m.finish(),
        });
    }

    // Invalid 5: `try_table` catch target label arity mismatch
    {
        let mut m = Module::new();
        let mut t = TypeSection::new();
        t.ty().function([ValType::I32, ValType::I64], []); // tag 0
        t.ty().function([], []); // func 0
        m.section(&t);
        let mut fs = FunctionSection::new();
        fs.function(1);
        m.section(&fs);
        let mut tags = TagSection::new();
        tags.tag(TagType {
            kind: TagKind::Exception,
            func_type_idx: 0,
        });
        m.section(&tags);
        let mut code = CodeSection::new();
        let mut f = Function::new([]);
        f.instruction(&Ins::Block(BlockType::Result(ValType::I32))); // only 1 result, tag pushes 2!
        f.instruction(&Ins::TryTable(
            BlockType::Empty,
            vec![Catch::One { tag: 0, label: 0 }].into(),
        ));
        f.instruction(&Ins::End);
        f.instruction(&Ins::I32Const(0));
        f.instruction(&Ins::End);
        f.instruction(&Ins::Drop);
        f.instruction(&Ins::End);
        code.function(&f);
        m.section(&code);
        out.push(TestCase {
            kind_tag: 105,
            expect_valid: false,
            expect_wasm2_reject: true,
            bytes: m.finish(),
        });
    }

    // Invalid 6: `try_table` `catch_ref` missing `exnref` on target label
    {
        let mut m = Module::new();
        let mut t = TypeSection::new();
        t.ty().function([ValType::I32], []);
        t.ty().function([], []);
        m.section(&t);
        let mut fs = FunctionSection::new();
        fs.function(1);
        m.section(&fs);
        let mut tags = TagSection::new();
        tags.tag(TagType {
            kind: TagKind::Exception,
            func_type_idx: 0,
        });
        m.section(&tags);
        let mut code = CodeSection::new();
        let mut f = Function::new([]);
        f.instruction(&Ins::Block(BlockType::Result(ValType::I32))); // missing exnref!
        f.instruction(&Ins::TryTable(
            BlockType::Empty,
            vec![Catch::OneRef { tag: 0, label: 0 }].into(),
        ));
        f.instruction(&Ins::End);
        f.instruction(&Ins::I32Const(0));
        f.instruction(&Ins::End);
        f.instruction(&Ins::Drop);
        f.instruction(&Ins::End);
        code.function(&f);
        m.section(&code);
        out.push(TestCase {
            kind_tag: 106,
            expect_valid: false,
            expect_wasm2_reject: true,
            bytes: m.finish(),
        });
    }

    // Invalid 7: Tag pointing to function type with non-empty results
    {
        let mut m = Module::new();
        let mut t = TypeSection::new();
        t.ty().function([ValType::I32], [ValType::I32]);
        m.section(&t);
        let mut tags = TagSection::new();
        tags.tag(TagType {
            kind: TagKind::Exception,
            func_type_idx: 0,
        });
        m.section(&tags);
        out.push(TestCase {
            kind_tag: 107,
            expect_valid: false,
            expect_wasm2_reject: true,
            bytes: m.finish(),
        });
    }

    // Invalid 8: `memory64` load passed `i32` address instead of `i64`
    {
        let mut m = Module::new();
        let mut t = TypeSection::new();
        t.ty().function([], [ValType::I32]);
        m.section(&t);
        let mut fs = FunctionSection::new();
        fs.function(0);
        m.section(&fs);
        let mut mems = MemorySection::new();
        mems.memory(MemoryType {
            minimum: 1,
            maximum: Some(4),
            memory64: true,
            shared: false,
            page_size_log2: None,
        });
        m.section(&mems);
        let mut code = CodeSection::new();
        let mut f = Function::new([]);
        f.instruction(&Ins::I32Const(0)); // WRONG: memory 0 is memory64!
        f.instruction(&Ins::I32Load(mem_arg(0, 2, 0)));
        f.instruction(&Ins::End);
        code.function(&f);
        m.section(&code);
        out.push(TestCase {
            kind_tag: 108,
            expect_valid: false,
            expect_wasm2_reject: true,
            bytes: m.finish(),
        });
    }

    // Invalid 9: Multi-memory out-of-bounds memory_index = 2 when only 2 memories exist
    {
        let mut m = Module::new();
        let mut t = TypeSection::new();
        t.ty().function([], [ValType::I32]);
        m.section(&t);
        let mut fs = FunctionSection::new();
        fs.function(0);
        m.section(&fs);
        let mut mems = MemorySection::new();
        mems.memory(MemoryType {
            minimum: 1,
            maximum: None,
            memory64: false,
            shared: false,
            page_size_log2: None,
        });
        mems.memory(MemoryType {
            minimum: 1,
            maximum: None,
            memory64: false,
            shared: false,
            page_size_log2: None,
        });
        m.section(&mems);
        let mut code = CodeSection::new();
        let mut f = Function::new([]);
        f.instruction(&Ins::I32Const(0));
        f.instruction(&Ins::I32Load(mem_arg(0, 2, 2)));
        f.instruction(&Ins::End);
        code.function(&f);
        m.section(&code);
        out.push(TestCase {
            kind_tag: 109,
            expect_valid: false,
            expect_wasm2_reject: true,
            bytes: m.finish(),
        });
    }

    // Invalid 10: Alignment larger than natural access width (i32.load align=3 > 2)
    {
        let mut m = Module::new();
        let mut t = TypeSection::new();
        t.ty().function([], [ValType::I32]);
        m.section(&t);
        let mut fs = FunctionSection::new();
        fs.function(0);
        m.section(&fs);
        let mut mems = MemorySection::new();
        mems.memory(MemoryType {
            minimum: 1,
            maximum: None,
            memory64: false,
            shared: false,
            page_size_log2: None,
        });
        m.section(&mems);
        let mut code = CodeSection::new();
        let mut f = Function::new([]);
        f.instruction(&Ins::I32Const(0));
        f.instruction(&Ins::I32Load(mem_arg(0, 3, 0)));
        f.instruction(&Ins::End);
        code.function(&f);
        m.section(&code);
        out.push(TestCase {
            kind_tag: 110,
            expect_valid: false,
            expect_wasm2_reject: true,
            bytes: m.finish(),
        });
    }

    // Invalid 11: `return_call` callee returns i64 inside function returning i32
    {
        let mut m = Module::new();
        let mut t = TypeSection::new();
        t.ty().function([], [ValType::I32]);
        t.ty().function([], [ValType::I64]);
        m.section(&t);
        let mut fs = FunctionSection::new();
        fs.function(0);
        fs.function(1);
        m.section(&fs);
        let mut code = CodeSection::new();
        let mut f0 = Function::new([]);
        f0.instruction(&Ins::ReturnCall(1)); // mismatch!
        f0.instruction(&Ins::End);
        let mut f1 = Function::new([]);
        f1.instruction(&Ins::I64Const(0));
        f1.instruction(&Ins::End);
        code.function(&f0);
        code.function(&f1);
        m.section(&code);
        out.push(TestCase {
            kind_tag: 111,
            expect_valid: false,
            expect_wasm2_reject: true,
            bytes: m.finish(),
        });
    }

    // Invalid 12: `struct.set` on immutable field
    {
        let mut m = Module::new();
        let mut t = TypeSection::new();
        t.ty().struct_([field(StorageType::Val(ValType::I32), false)]);
        t.ty().function([], []);
        m.section(&t);
        let mut fs = FunctionSection::new();
        fs.function(1);
        m.section(&fs);
        let mut code = CodeSection::new();
        let mut f = Function::new([]);
        f.instruction(&Ins::I32Const(1));
        f.instruction(&Ins::StructNew(0));
        f.instruction(&Ins::I32Const(2));
        f.instruction(&Ins::StructSet {
            struct_type_index: 0,
            field_index: 0,
        });
        f.instruction(&Ins::End);
        code.function(&f);
        m.section(&code);
        out.push(TestCase {
            kind_tag: 112,
            expect_valid: false,
            expect_wasm2_reject: true,
            bytes: m.finish(),
        });
    }

    // Invalid 13: `struct.get` with out-of-range field index
    {
        let mut m = Module::new();
        let mut t = TypeSection::new();
        t.ty().struct_([field(StorageType::Val(ValType::I32), false)]);
        t.ty().function([], [ValType::I32]);
        m.section(&t);
        let mut fs = FunctionSection::new();
        fs.function(1);
        m.section(&fs);
        let mut code = CodeSection::new();
        let mut f = Function::new([]);
        f.instruction(&Ins::I32Const(1));
        f.instruction(&Ins::StructNew(0));
        f.instruction(&Ins::StructGet {
            struct_type_index: 0,
            field_index: 5,
        });
        f.instruction(&Ins::End);
        code.function(&f);
        m.section(&code);
        out.push(TestCase {
            kind_tag: 113,
            expect_valid: false,
            expect_wasm2_reject: true,
            bytes: m.finish(),
        });
    }

    // Invalid 14: Uninitialized non-nullable GC local read (`local.get`)
    {
        let mut m = Module::new();
        let mut t = TypeSection::new();
        t.ty().struct_([field(StorageType::Val(ValType::I32), false)]);
        t.ty().function([], [ValType::I32]);
        m.section(&t);
        let mut fs = FunctionSection::new();
        fs.function(1);
        m.section(&fs);
        let mut code = CodeSection::new();
        let mut f = Function::new([(1, ref_concrete(0, false))]);
        f.instruction(&Ins::LocalGet(0)); // NOT initialized!
        f.instruction(&Ins::StructGet {
            struct_type_index: 0,
            field_index: 0,
        });
        f.instruction(&Ins::End);
        code.function(&f);
        m.section(&code);
        out.push(TestCase {
            kind_tag: 114,
            expect_valid: false,
            expect_wasm2_reject: true,
            bytes: m.finish(),
        });
    }

    // Invalid 15: Non-constant instruction (`i32.div_s`) in global initializer
    {
        let mut m = Module::new();
        let mut g = GlobalSection::new();
        g.global(
            GlobalType {
                val_type: ValType::I32,
                mutable: false,
                shared: false,
            },
            &ConstExpr::extended([Ins::I32Const(10), Ins::I32Const(2), Ins::I32DivS]),
        );
        m.section(&g);
        out.push(TestCase {
            kind_tag: 115,
            expect_valid: false,
            expect_wasm2_reject: true,
            bytes: m.finish(),
        });
    }

    // Invalid 16: Truncated Wasm binary
    {
        let mut bytes = build_gc_rec_module(0);
        bytes.truncate(bytes.len() / 2);
        out.push(TestCase {
            kind_tag: 116,
            expect_valid: false,
            expect_wasm2_reject: true,
            bytes,
        });
    }

    out
}

/// Generate the full 48-module Wasm 3.0 validation test corpus.
pub fn generate_corpus() -> Vec<TestCase> {
    let mut cases = Vec::with_capacity(48);

    for v in 0..6 {
        cases.push(TestCase {
            kind_tag: 10 + v,
            expect_valid: true,
            expect_wasm2_reject: true,
            bytes: build_gc_rec_module(v),
        });
    }
    for v in 0..6 {
        cases.push(TestCase {
            kind_tag: 20 + v,
            expect_valid: true,
            expect_wasm2_reject: true,
            bytes: build_try_table_module(v),
        });
    }
    for v in 0..6 {
        cases.push(TestCase {
            kind_tag: 30 + v,
            expect_valid: true,
            expect_wasm2_reject: true,
            bytes: build_mem64_multimem_module(v),
        });
    }
    for v in 0..5 {
        cases.push(TestCase {
            kind_tag: 40 + v,
            expect_valid: true,
            expect_wasm2_reject: true,
            bytes: build_tailcall_funcref_module(v),
        });
    }
    for v in 0..5 {
        cases.push(TestCase {
            kind_tag: 50 + v,
            expect_valid: true,
            expect_wasm2_reject: true,
            bytes: build_relaxed_simd_module(v),
        });
    }
    for v in 0..4 {
        cases.push(TestCase {
            kind_tag: 60 + v,
            expect_valid: true,
            expect_wasm2_reject: true,
            bytes: build_kitchen_sink_module(v),
        });
    }

    cases.extend(build_invalid_cases());
    cases
}
