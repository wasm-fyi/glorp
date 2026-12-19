extern crate alloc;

use alloc::vec;
use alloc::vec::Vec;
use wasm_encoder::{
    BlockType, CodeSection, ElementSection, Elements, Function, FunctionSection, HeapType,
    Instruction, Module, RefType, TableSection, TableType, TypeSection, ValType,
};

pub struct PolyStressCase {
    pub id: u32,
    pub expected_valid: bool,
    pub bytes: Vec<u8>,
}

fn base_module_shell() -> (Module, TypeSection) {
    let m = Module::new();
    let mut types = TypeSection::new();
    types.ty().function([ValType::I32], [ValType::I32]);                        // 0: main
    types.ty().function([], [ValType::I32, ValType::FUNCREF]);                  // 1: mv (i32, funcref)
    types.ty().function([], [ValType::I32, ValType::I64]);                      // 2: mv (i32, i64)
    types.ty().function([ValType::I32, ValType::I64], [ValType::I32, ValType::EXTERNREF]); // 3: loop
    (m, types)
}

fn add_tables_and_funcs(m: &mut Module) {
    let mut funcs = FunctionSection::new();
    funcs.function(0);
    m.section(&funcs);

    let mut tables = TableSection::new();
    tables.table(TableType {
        element_type: RefType::FUNCREF,
        minimum: 2,
        maximum: Some(4),
        table64: false,
        shared: false,
    });
    tables.table(TableType {
        element_type: RefType::EXTERNREF,
        minimum: 2,
        maximum: Some(4),
        table64: false,
        shared: false,
    });
    m.section(&tables);

    let mut elems = ElementSection::new();
    elems.declared(Elements::Functions(alloc::borrow::Cow::Borrowed(&[0u32])));
    m.section(&elems);
}

fn case_multivalue_br_table_poly(mismatch_arity: bool, mismatch_type: bool) -> Vec<u8> {
    let (mut m, types) = base_module_shell();
    m.section(&types);
    add_tables_and_funcs(&mut m);

    let mut code = CodeSection::new();
    let mut f = Function::new([]);
    // outer block 0: (result i32, funcref)
    f.instruction(&Instruction::Block(BlockType::FunctionType(1)));
    // middle block 1: (result i32, funcref) unless mismatch test
    if mismatch_arity {
        f.instruction(&Instruction::Block(BlockType::Result(ValType::I32)));
    } else if mismatch_type {
        f.instruction(&Instruction::Block(BlockType::FunctionType(2)));
    } else {
        f.instruction(&Instruction::Block(BlockType::FunctionType(1)));
    }
    // inner block 2: (result i32, funcref)
    f.instruction(&Instruction::Block(BlockType::FunctionType(1)));
    f.instruction(&Instruction::I32Const(42));
    f.instruction(&Instruction::I32Extend8S);
    f.instruction(&Instruction::RefFunc(0));
    f.instruction(&Instruction::LocalGet(0));
    f.instruction(&Instruction::BrTable(
        alloc::borrow::Cow::Borrowed(&[0u32, 1u32]),
        2u32,
    ));
    // Polymorphic unreachable tail after br_table
    f.instruction(&Instruction::I64Add);
    f.instruction(&Instruction::I64Extend32S);
    f.instruction(&Instruction::Drop);
    f.instruction(&Instruction::I32Const(1));
    f.instruction(&Instruction::RefNull(HeapType::FUNC));
    f.instruction(&Instruction::End); // end block 2 -> (i32, funcref)
    if mismatch_arity {
        f.instruction(&Instruction::Drop);
        f.instruction(&Instruction::End);
        f.instruction(&Instruction::RefNull(HeapType::FUNC));
    } else if mismatch_type {
        f.instruction(&Instruction::Drop);
        f.instruction(&Instruction::Drop);
        f.instruction(&Instruction::I32Const(0));
        f.instruction(&Instruction::RefNull(HeapType::FUNC));
        f.instruction(&Instruction::End);
    } else {
        f.instruction(&Instruction::End); // end block 1 -> (i32, funcref)
    }
    f.instruction(&Instruction::End); // end block 0 -> (i32, funcref)
    f.instruction(&Instruction::RefIsNull);
    f.instruction(&Instruction::I32Add);
    f.instruction(&Instruction::End);
    code.function(&f);
    m.section(&code);
    m.finish()
}

fn case_typed_select(use_untyped_on_ref: bool, externref_untyped: bool, mismatch_arm: bool) -> Vec<u8> {
    let (mut m, types) = base_module_shell();
    m.section(&types);
    add_tables_and_funcs(&mut m);

    let mut code = CodeSection::new();
    let mut f2 = Function::new([]);
    f2.instruction(&Instruction::I32Const(1)); // idx for table.set
    if externref_untyped {
        f2.instruction(&Instruction::RefNull(HeapType::EXTERN));
        f2.instruction(&Instruction::I32Const(0));
        f2.instruction(&Instruction::TableGet(1));
        f2.instruction(&Instruction::LocalGet(0));
        f2.instruction(&Instruction::Select);
        f2.instruction(&Instruction::TableSet(1));
    } else {
        f2.instruction(&Instruction::I32Const(0));
        f2.instruction(&Instruction::TableGet(0));
        if mismatch_arm {
            f2.instruction(&Instruction::RefNull(HeapType::EXTERN));
        } else {
            f2.instruction(&Instruction::RefFunc(0));
        }
        f2.instruction(&Instruction::LocalGet(0));
        if use_untyped_on_ref {
            f2.instruction(&Instruction::Select);
        } else {
            f2.instruction(&Instruction::TypedSelect(ValType::FUNCREF));
        }
        f2.instruction(&Instruction::TableSet(0));
    }
    f2.instruction(&Instruction::I32Const(0));
    f2.instruction(&Instruction::TableGet(0));
    f2.instruction(&Instruction::RefIsNull);
    f2.instruction(&Instruction::End);

    code.function(&f2);
    m.section(&code);
    m.finish()
}

fn case_multivalue_loop_and_unreachable(bad_pre_unreachable: bool) -> Vec<u8> {
    let (mut m, types) = base_module_shell();
    m.section(&types);
    add_tables_and_funcs(&mut m);

    let mut code = CodeSection::new();
    let mut f = Function::new([]);
    f.instruction(&Instruction::LocalGet(0));
    f.instruction(&Instruction::I64Const(7));
    f.instruction(&Instruction::Loop(BlockType::FunctionType(3))); // params (i32, i64) -> results (i32, externref)
    f.instruction(&Instruction::Drop); // drop i64
    f.instruction(&Instruction::I32Extend16S);
    f.instruction(&Instruction::I64Const(9));
    if bad_pre_unreachable {
        // Invalid: i32.extend8_s on i64 BEFORE unreachable!
        f.instruction(&Instruction::I32Extend8S);
    }
    f.instruction(&Instruction::Unreachable);
    // Polymorphic after unreachable: even mismatched stack ops must validate
    f.instruction(&Instruction::I32Extend8S);
    f.instruction(&Instruction::TypedSelect(ValType::EXTERNREF));
    f.instruction(&Instruction::Drop);
    f.instruction(&Instruction::Br(0)); // br to loop expects (i32, i64) -> valid from bottom!
    f.instruction(&Instruction::End);
    f.instruction(&Instruction::Drop); // drop externref
    f.instruction(&Instruction::End);
    code.function(&f);
    m.section(&code);
    m.finish()
}

pub fn build_poly_stress_cases() -> Vec<PolyStressCase> {
    vec![
        PolyStressCase { id: 1, expected_valid: true,  bytes: case_multivalue_br_table_poly(false, false) },
        PolyStressCase { id: 2, expected_valid: true,  bytes: case_typed_select(false, false, false) },
        PolyStressCase { id: 3, expected_valid: true,  bytes: case_multivalue_loop_and_unreachable(false) },
        PolyStressCase { id: 4, expected_valid: false, bytes: case_multivalue_br_table_poly(true, false) },
        PolyStressCase { id: 5, expected_valid: false, bytes: case_multivalue_br_table_poly(false, true) },
        PolyStressCase { id: 6, expected_valid: false, bytes: case_typed_select(true, false, false) },
        PolyStressCase { id: 7, expected_valid: false, bytes: case_typed_select(false, true, false) },
        PolyStressCase { id: 8, expected_valid: false, bytes: case_typed_select(false, false, true) },
        PolyStressCase { id: 9, expected_valid: false, bytes: case_multivalue_loop_and_unreachable(true) },
    ]
}
