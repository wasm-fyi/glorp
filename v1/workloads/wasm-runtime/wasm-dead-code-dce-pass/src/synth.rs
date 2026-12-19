use alloc::vec::Vec;
use wasm_encoder::{
    CodeSection, ConstExpr, DataSection, ElementSection, Elements, ExportKind, ExportSection,
    Function, FunctionSection, GlobalSection, GlobalType, Instruction, MemorySection, MemoryType,
    Module, RefType, StartSection, TableSection, TableType, TypeSection, ValType,
};

#[allow(dead_code)]
pub struct SynthModuleSpec {
    pub num_funcs: u32,
    pub live_expected: u32,
    pub data_live_expected: u32,
    pub has_start: bool,
    pub has_indirect_table: bool,
}

fn emit_leaf_fn(val: i32) -> Function {
    let mut f = Function::new([]);
    f.instruction(&Instruction::I32Const(val));
    f.instruction(&Instruction::End);
    f
}

fn emit_unary_chain_fn(callee: u32, delta: i32) -> Function {
    let mut f = Function::new([]);
    f.instruction(&Instruction::LocalGet(0));
    f.instruction(&Instruction::Call(callee));
    f.instruction(&Instruction::I32Const(delta));
    f.instruction(&Instruction::I32Add);
    f.instruction(&Instruction::End);
    f
}

fn emit_binary_join_fn(c1: u32, c2: u32) -> Function {
    let mut f = Function::new([]);
    f.instruction(&Instruction::LocalGet(0));
    f.instruction(&Instruction::Call(c1));
    f.instruction(&Instruction::LocalGet(1));
    f.instruction(&Instruction::Call(c2));
    f.instruction(&Instruction::I32Xor);
    f.instruction(&Instruction::End);
    f
}

/// KAT Module 0:
/// - fn 0..2: live chain (export "entry" -> fn 0 -> fn 1 -> fn 2)
/// - fn 3..5: dead 3-node cycle (3 -> 4 -> 5 -> 3)
/// - fn 6..7: dead leaf & dead caller (6 -> 7)
/// - 1 exported memory + 2 active data segments (live) + 2 passive data segments (dead)
pub fn build_kat_cycle_module() -> (Vec<u8>, SynthModuleSpec) {
    let mut m = Module::new();

    let mut types = TypeSection::new();
    types.ty().function([], [ValType::I32]); // 0: () -> i32
    types.ty().function([ValType::I32], [ValType::I32]); // 1: (i32) -> i32
    m.section(&types);

    let mut funcs = FunctionSection::new();
    funcs.function(0); // fn 0: entry (live)
    funcs.function(1); // fn 1: helper1 (live)
    funcs.function(1); // fn 2: helper2 (live)
    funcs.function(1); // fn 3: dead cycle A
    funcs.function(1); // fn 4: dead cycle B
    funcs.function(1); // fn 5: dead cycle C
    funcs.function(0); // fn 6: dead caller
    funcs.function(0); // fn 7: dead leaf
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

    let mut exports = ExportSection::new();
    exports.export("entry", ExportKind::Func, 0);
    exports.export("memory", ExportKind::Memory, 0);
    m.section(&exports);

    let mut code = CodeSection::new();
    // fn 0: call fn 1(41)
    let mut f0 = Function::new([]);
    f0.instruction(&Instruction::I32Const(41));
    f0.instruction(&Instruction::Call(1));
    f0.instruction(&Instruction::End);
    code.function(&f0);

    // fn 1: call fn 2(arg0) + 1
    code.function(&emit_unary_chain_fn(2, 1));

    // fn 2: arg0 * 3
    let mut f2 = Function::new([]);
    f2.instruction(&Instruction::LocalGet(0));
    f2.instruction(&Instruction::I32Const(3));
    f2.instruction(&Instruction::I32Mul);
    f2.instruction(&Instruction::End);
    code.function(&f2);

    // fn 3 -> fn 4 -> fn 5 -> fn 3 (unreachable cycle)
    code.function(&emit_unary_chain_fn(4, 7));
    code.function(&emit_unary_chain_fn(5, 11));
    code.function(&emit_unary_chain_fn(3, 13));

    // fn 6 -> fn 7 (unreachable)
    let mut f6 = Function::new([]);
    f6.instruction(&Instruction::Call(7));
    f6.instruction(&Instruction::End);
    code.function(&f6);
    code.function(&emit_leaf_fn(99));
    m.section(&code);

    let mut data = DataSection::new();
    data.active(0, &ConstExpr::i32_const(0), b"LIVE_HDR".iter().copied());
    data.passive(b"DEAD_PASSIVE_0".iter().copied());
    data.active(0, &ConstExpr::i32_const(64), b"LIVE_TBL".iter().copied());
    data.passive(b"DEAD_PASSIVE_1".iter().copied());
    m.section(&data);

    (
        m.finish(),
        SynthModuleSpec {
            num_funcs: 8,
            live_expected: 3,
            data_live_expected: 2,
            has_start: false,
            has_indirect_table: false,
        },
    )
}

/// KAT Module 1:
/// - fn 0 (start): calls fn 1
/// - fn 1: start helper
/// - fn 2 (export "dispatch"): call_indirect into table 0
/// - fn 3, fn 4: inside active elem segment on table 0 (live via call_indirect!)
/// - fn 5: dead function NOT in active elem segment
/// - fn 6: inside passive elem segment (never table.init'd -> dead!)
pub fn build_kat_indirect_start_module() -> (Vec<u8>, SynthModuleSpec) {
    let mut m = Module::new();

    let mut types = TypeSection::new();
    types.ty().function([], []); // 0: () -> ()
    types.ty().function([ValType::I32], [ValType::I32]); // 1: (i32) -> i32
    types.ty().function([ValType::I32, ValType::I32], [ValType::I32]); // 2: unused type
    m.section(&types);

    let mut funcs = FunctionSection::new();
    funcs.function(0); // fn 0: start
    funcs.function(0); // fn 1: start helper
    funcs.function(1); // fn 2: dispatch (export)
    funcs.function(1); // fn 3: table target 0
    funcs.function(1); // fn 4: table target 1
    funcs.function(1); // fn 5: dead function
    funcs.function(1); // fn 6: dead passive-elem target
    m.section(&funcs);

    let mut tables = TableSection::new();
    tables.table(TableType {
        element_type: RefType::FUNCREF,
        minimum: 4,
        maximum: Some(4),
        table64: false,
        shared: false,
    });
    m.section(&tables);

    let mut globals = GlobalSection::new();
    globals.global(
        GlobalType {
            val_type: ValType::I32,
            mutable: true,
            shared: false,
        },
        &ConstExpr::i32_const(0),
    );
    m.section(&globals);

    let mut exports = ExportSection::new();
    exports.export("dispatch", ExportKind::Func, 2);
    m.section(&exports);

    m.section(&StartSection { function_index: 0 });

    let mut elems = ElementSection::new();
    elems.active(
        Some(0),
        &ConstExpr::i32_const(0),
        Elements::Functions(alloc::borrow::Cow::Borrowed(&[3u32, 4u32])),
    );
    elems.passive(Elements::Functions(alloc::borrow::Cow::Borrowed(&[6u32])));
    m.section(&elems);

    let mut code = CodeSection::new();
    // fn 0: call 1
    let mut f0 = Function::new([]);
    f0.instruction(&Instruction::Call(1));
    f0.instruction(&Instruction::End);
    code.function(&f0);

    // fn 1: global.set 0 = 42
    let mut f1 = Function::new([]);
    f1.instruction(&Instruction::I32Const(42));
    f1.instruction(&Instruction::GlobalSet(0));
    f1.instruction(&Instruction::End);
    code.function(&f1);

    // fn 2: call_indirect type 1 on table 0
    let mut f2 = Function::new([]);
    f2.instruction(&Instruction::LocalGet(0));
    f2.instruction(&Instruction::I32Const(1));
    f2.instruction(&Instruction::I32And);
    f2.instruction(&Instruction::CallIndirect {
        type_index: 1,
        table_index: 0,
    });
    f2.instruction(&Instruction::GlobalGet(0));
    f2.instruction(&Instruction::I32Add);
    f2.instruction(&Instruction::End);
    code.function(&f2);

    // fn 3, fn 4: table targets
    let mut f3 = Function::new([]);
    f3.instruction(&Instruction::LocalGet(0));
    f3.instruction(&Instruction::I32Const(10));
    f3.instruction(&Instruction::I32Add);
    f3.instruction(&Instruction::End);
    code.function(&f3);

    let mut f4 = Function::new([]);
    f4.instruction(&Instruction::LocalGet(0));
    f4.instruction(&Instruction::I32Const(20));
    f4.instruction(&Instruction::I32Add);
    f4.instruction(&Instruction::End);
    code.function(&f4);

    // fn 5, fn 6: dead
    code.function(&emit_unary_chain_fn(5, 1));
    code.function(&emit_unary_chain_fn(6, 2));
    m.section(&code);

    (
        m.finish(),
        SynthModuleSpec {
            num_funcs: 7,
            live_expected: 5,
            data_live_expected: 0,
            has_start: true,
            has_indirect_table: true,
        },
    )
}

/// Procedural large module (32..64 functions) with deterministic call graph,
/// dead clusters, indirect table dispatch, and active+passive data segments.
pub fn build_procedural_module(seed: u64, num_funcs: u32) -> Vec<u8> {
    let mut rng = seed;
    let mut next_u32 = || -> u32 {
        rng ^= rng << 13;
        rng ^= rng >> 7;
        rng ^= rng << 17;
        (rng >> 16) as u32
    };

    let mut m = Module::new();

    let mut types = TypeSection::new();
    types.ty().function([], [ValType::I32]); // 0
    types.ty().function([ValType::I32], [ValType::I32]); // 1
    types.ty().function([ValType::I32, ValType::I32], [ValType::I32]); // 2
    m.section(&types);

    let live_core = num_funcs / 2;
    let mut funcs = FunctionSection::new();
    for i in 0..num_funcs {
        let ty = if i % 5 == 0 {
            0
        } else if i % 5 == 4 {
            2
        } else {
            1
        };
        funcs.function(ty);
    }
    m.section(&funcs);

    let mut tables = TableSection::new();
    tables.table(TableType {
        element_type: RefType::FUNCREF,
        minimum: 4,
        maximum: Some(4),
        table64: false,
        shared: false,
    });
    m.section(&tables);

    let mut mems = MemorySection::new();
    mems.memory(MemoryType {
        minimum: 1,
        maximum: None,
        memory64: false,
        shared: false,
        page_size_log2: None,
    });
    m.section(&mems);

    let mut exports = ExportSection::new();
    exports.export("api_a", ExportKind::Func, 0);
    exports.export("api_b", ExportKind::Func, 1);
    exports.export("mem", ExportKind::Memory, 0);
    m.section(&exports);

    // Table holds 2 functions from live_core region (indirect dispatch)
    let t0 = (live_core / 2).max(2).min(live_core - 1);
    let t1 = (t0 + 1).min(live_core - 1);
    // Ensure t0, t1 have type 1
    let mut elems = ElementSection::new();
    elems.active(
        Some(0),
        &ConstExpr::i32_const(0),
        Elements::Functions(alloc::borrow::Cow::Borrowed(&[
            if t0 % 5 == 0 || t0 % 5 == 4 { 2 } else { t0 },
            if t1 % 5 == 0 || t1 % 5 == 4 { 3 } else { t1 },
        ])),
    );
    m.section(&elems);

    let mut code = CodeSection::new();
    for i in 0..num_funcs {
        let ty = if i % 5 == 0 {
            0
        } else if i % 5 == 4 {
            2
        } else {
            1
        };
        if i < live_core {
            // Wire within [0, live_core) so [live_core, num_funcs) stays strictly dead!
            if ty == 0 {
                let mut f = Function::new([]);
                let c = 1 + (next_u32() % (live_core - 1));
                if c % 5 == 0 {
                    f.instruction(&Instruction::Call(c));
                } else {
                    f.instruction(&Instruction::I32Const((i * 7) as i32));
                }
                f.instruction(&Instruction::End);
                code.function(&f);
            } else if ty == 1 {
                if i == 1 {
                    // Use call_indirect via table 0
                    let mut f = Function::new([]);
                    f.instruction(&Instruction::LocalGet(0));
                    f.instruction(&Instruction::LocalGet(0));
                    f.instruction(&Instruction::I32Const(1));
                    f.instruction(&Instruction::I32And);
                    f.instruction(&Instruction::CallIndirect {
                        type_index: 1,
                        table_index: 0,
                    });
                    f.instruction(&Instruction::End);
                    code.function(&f);
                } else {
                    // Find a type-1 or type-0 callee in live_core
                    let mut target = (i + 1) % live_core;
                    while target % 5 != 1 && target % 5 != 2 && target % 5 != 3 {
                        target = (target + 1) % live_core;
                    }
                    code.function(&emit_unary_chain_fn(target, (i as i32) + 3));
                }
            } else {
                let c1 = 1 + (next_u32() % 3); // types 1..3
                let c2 = 2;
                code.function(&emit_binary_join_fn(c1, c2));
            }
        } else {
            // Dead island [live_core, num_funcs): cyclic calls among dead functions only
            let dead_span = num_funcs - live_core;
            if ty == 0 {
                code.function(&emit_leaf_fn((i as i32) * 17));
            } else if ty == 1 {
                let mut target = live_core + ((i - live_core + 1) % dead_span);
                let mut guard = 0;
                while (target % 5 == 0 || target % 5 == 4) && guard < dead_span {
                    target = live_core + ((target - live_core + 1) % dead_span);
                    guard += 1;
                }
                if target % 5 == 0 || target % 5 == 4 {
                    let mut f = Function::new([]);
                    f.instruction(&Instruction::LocalGet(0));
                    f.instruction(&Instruction::End);
                    code.function(&f);
                } else {
                    code.function(&emit_unary_chain_fn(target, 5));
                }
            } else {
                let mut f = Function::new([]);
                f.instruction(&Instruction::LocalGet(0));
                f.instruction(&Instruction::LocalGet(1));
                f.instruction(&Instruction::I32Add);
                f.instruction(&Instruction::End);
                code.function(&f);
            }
        }
    }
    m.section(&code);

    let mut data = DataSection::new();
    data.active(0, &ConstExpr::i32_const(0), b"PROC_LIVE_0".iter().copied());
    data.passive(b"PROC_DEAD_PASSIVE_0".iter().copied());
    data.active(0, &ConstExpr::i32_const(128), b"PROC_LIVE_1".iter().copied());
    data.passive(b"PROC_DEAD_PASSIVE_1".iter().copied());
    m.section(&data);

    m.finish()
}
