use alloc::borrow::Cow;
use alloc::vec;
use alloc::vec::Vec;
use wasm_encoder::{
    CodeSection, ConstExpr, DataSection, ElementSection, Elements, ExportKind, ExportSection,
    Function, FunctionSection, GlobalSection, GlobalType, Instruction, MemorySection, MemoryType,
    Module, RefType, StartSection, TableSection, TableType, TypeSection, ValType,
};

pub fn build_test_module(variant: u32) -> Vec<u8> {
    let mut module = Module::new();

    // Types:
    // 0: () -> ()
    // 1: (i32) -> i32
    // 2: (i32, i32) -> i32
    let mut types = TypeSection::new();
    types.ty().function([], []);
    types.ty().function([ValType::I32], [ValType::I32]);
    types.ty().function([ValType::I32, ValType::I32], [ValType::I32]);
    module.section(&types);

    // Functions (12 functions: mix of live, start-reachable, table-reachable, and dead cycles)
    // 0: start_init () -> ()          [LIVE via start]
    // 1: live_entry (i32) -> i32      [LIVE via export "run"]
    // 2: live_helper (i32,i32) -> i32 [LIVE via call from 1]
    // 3: indirect_op (i32) -> i32     [LIVE via active elem in table 0 + call_indirect in 1]
    // 4: dead_leaf (i32) -> i32       [DEAD]
    // 5: dead_cycle_a (i32) -> i32    [DEAD cycle 5 <-> 6]
    // 6: dead_cycle_b (i32) -> i32    [DEAD cycle 5 <-> 6]
    // 7: ref_target (i32) -> i32      [LIVE via ref.func in 2]
    // 8: dead_table_fn (i32) -> i32   [DEAD passive elem / unused]
    // 9: dead_chain_1 (i32) -> i32    [DEAD -> 4, 10]
    // 10: dead_chain_2 (i32,i32)->i32 [DEAD]
    // 11: live_tail (i32) -> i32      [LIVE via 7]
    let type_indices = [0u32, 1, 2, 1, 1, 1, 1, 1, 1, 1, 2, 1];
    let mut funcs = FunctionSection::new();
    for &t in &type_indices {
        funcs.function(t);
    }
    module.section(&funcs);

    // Table 0: funcref
    let mut tables = TableSection::new();
    tables.table(TableType {
        element_type: RefType::FUNCREF,
        minimum: 4,
        maximum: Some(4),
        table64: false,
        shared: false,
    });
    module.section(&tables);

    // Memory 0
    let mut mems = MemorySection::new();
    mems.memory(MemoryType {
        minimum: 1,
        maximum: Some(1),
        memory64: false,
        shared: false,
        page_size_log2: None,
    });
    module.section(&mems);

    // Globals:
    // 0: i32 mut (LIVE via start_init)
    // 1: i32 immut (DEAD)
    // 2: i32 mut (LIVE via live_helper)
    // 3: i32 immut (DEAD)
    let mut globals = GlobalSection::new();
    globals.global(
        GlobalType { val_type: ValType::I32, mutable: true, shared: false },
        &ConstExpr::i32_const(10 + variant as i32),
    );
    globals.global(
        GlobalType { val_type: ValType::I32, mutable: false, shared: false },
        &ConstExpr::i32_const(999),
    );
    globals.global(
        GlobalType { val_type: ValType::I32, mutable: true, shared: false },
        &ConstExpr::i32_const(42),
    );
    globals.global(
        GlobalType { val_type: ValType::I32, mutable: false, shared: false },
        &ConstExpr::i32_const(777),
    );
    module.section(&globals);

    // Exports: "run" -> func 1, "memory" -> mem 0
    let mut exports = ExportSection::new();
    exports.export("run", ExportKind::Func, 1);
    exports.export("memory", ExportKind::Memory, 0);
    module.section(&exports);

    // Start: func 0
    module.section(&StartSection { function_index: 0 });

    // Elements:
    // Elem 0: active in table 0 at offset 0 -> [func 3] (LIVE)
    // Elem 1: declarative -> [func 7] (referenced by ref.func in 2)
    // Elem 2: passive -> [func 8] (DEAD!)
    let mut elems = ElementSection::new();
    elems.active(
        Some(0),
        &ConstExpr::i32_const(0),
        Elements::Functions(Cow::Borrowed(&[3])),
    );
    elems.declared(Elements::Functions(Cow::Borrowed(&[7])));
    elems.passive(Elements::Functions(Cow::Borrowed(&[8])));
    module.section(&elems);

    // Code bodies
    let mut code = CodeSection::new();

    // 0: start_init
    let mut f0 = Function::new([]);
    f0.instruction(&Instruction::I32Const(123 + variant as i32));
    f0.instruction(&Instruction::GlobalSet(0));
    f0.instruction(&Instruction::End);
    code.function(&f0);

    // 1: live_entry(x) -> live_helper(x, x+1) + call_indirect(0, x)
    let mut f1 = Function::new([]);
    f1.instruction(&Instruction::LocalGet(0));
    f1.instruction(&Instruction::LocalGet(0));
    f1.instruction(&Instruction::I32Const(1));
    f1.instruction(&Instruction::I32Add);
    f1.instruction(&Instruction::Call(2));
    f1.instruction(&Instruction::LocalGet(0));
    f1.instruction(&Instruction::I32Const(0));
    f1.instruction(&Instruction::CallIndirect { type_index: 1, table_index: 0 });
    f1.instruction(&Instruction::I32Add);
    f1.instruction(&Instruction::End);
    code.function(&f1);

    // 2: live_helper(a, b) -> a + b + global.get 2 + call 7 (via ref.func)
    let mut f2 = Function::new([]);
    f2.instruction(&Instruction::LocalGet(0));
    f2.instruction(&Instruction::LocalGet(1));
    f2.instruction(&Instruction::I32Add);
    f2.instruction(&Instruction::GlobalGet(2));
    f2.instruction(&Instruction::I32Add);
    f2.instruction(&Instruction::RefFunc(7));
    f2.instruction(&Instruction::Drop);
    f2.instruction(&Instruction::LocalGet(0));
    f2.instruction(&Instruction::Call(7));
    f2.instruction(&Instruction::I32Add);
    f2.instruction(&Instruction::End);
    code.function(&f2);

    // 3: indirect_op(x) -> x * 3 + global.get 0
    let mut f3 = Function::new([]);
    f3.instruction(&Instruction::LocalGet(0));
    f3.instruction(&Instruction::I32Const(3));
    f3.instruction(&Instruction::I32Mul);
    f3.instruction(&Instruction::GlobalGet(0));
    f3.instruction(&Instruction::I32Add);
    f3.instruction(&Instruction::End);
    code.function(&f3);

    // 4: dead_leaf(x) -> x + global.get 1
    let mut f4 = Function::new([]);
    f4.instruction(&Instruction::LocalGet(0));
    f4.instruction(&Instruction::GlobalGet(1));
    f4.instruction(&Instruction::I32Add);
    f4.instruction(&Instruction::End);
    code.function(&f4);

    // 5: dead_cycle_a(x) -> call 6
    let mut f5 = Function::new([]);
    f5.instruction(&Instruction::LocalGet(0));
    f5.instruction(&Instruction::Call(6));
    f5.instruction(&Instruction::End);
    code.function(&f5);

    // 6: dead_cycle_b(x) -> call 5 + global.get 3
    let mut f6 = Function::new([]);
    f6.instruction(&Instruction::LocalGet(0));
    f6.instruction(&Instruction::Call(5));
    f6.instruction(&Instruction::GlobalGet(3));
    f6.instruction(&Instruction::I32Add);
    f6.instruction(&Instruction::End);
    code.function(&f6);

    // 7: ref_target(x) -> call 11
    let mut f7 = Function::new([]);
    f7.instruction(&Instruction::LocalGet(0));
    f7.instruction(&Instruction::Call(11));
    f7.instruction(&Instruction::End);
    code.function(&f7);

    // 8: dead_table_fn(x) -> call 4
    let mut f8 = Function::new([]);
    f8.instruction(&Instruction::LocalGet(0));
    f8.instruction(&Instruction::Call(4));
    f8.instruction(&Instruction::End);
    code.function(&f8);

    // 9: dead_chain_1(x) -> call 10(x, call 4(x))
    let mut f9 = Function::new([]);
    f9.instruction(&Instruction::LocalGet(0));
    f9.instruction(&Instruction::LocalGet(0));
    f9.instruction(&Instruction::Call(4));
    f9.instruction(&Instruction::Call(10));
    f9.instruction(&Instruction::End);
    code.function(&f9);

    // 10: dead_chain_2(a, b) -> a ^ b
    let mut f10 = Function::new([]);
    f10.instruction(&Instruction::LocalGet(0));
    f10.instruction(&Instruction::LocalGet(1));
    f10.instruction(&Instruction::I32Xor);
    f10.instruction(&Instruction::End);
    code.function(&f10);

    // 11: live_tail(x) -> x + 7
    let mut f11 = Function::new([]);
    f11.instruction(&Instruction::LocalGet(0));
    f11.instruction(&Instruction::I32Const(7));
    f11.instruction(&Instruction::I32Add);
    f11.instruction(&Instruction::End);
    code.function(&f11);

    module.section(&code);

    // Data: active segment 0 (live) + passive segment 1 (dead)
    let mut data = DataSection::new();
    data.active(0, &ConstExpr::i32_const(0), vec![1, 2, 3, 4]);
    data.passive(vec![9, 8, 7, 6]);
    module.section(&data);

    module.finish()
}
