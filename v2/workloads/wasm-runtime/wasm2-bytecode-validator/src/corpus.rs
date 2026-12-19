extern crate alloc;

use alloc::vec;
use alloc::vec::Vec;
use wasm_encoder::{
    BlockType, CodeSection, ConstExpr, DataCountSection, DataSection, ElementSection, Elements,
    ExportKind, ExportSection, Function, FunctionSection, GlobalSection, GlobalType,
    Instruction, MemArg, MemorySection, MemoryType, Module, RefType, TableSection, TableType,
    TypeSection, ValType,
};

pub struct TestCase {
    pub id: u32,
    pub expected_valid_wasm2: bool,
    pub bytes: Vec<u8>,
}

fn build_simd_kernel_module(bad_align: bool, bad_shuffle: bool, bad_lane: bool) -> Vec<u8> {
    let mut m = Module::new();
    let mut types = TypeSection::new();
    types.ty().function([ValType::I32, ValType::I32], [ValType::I32]);
    m.section(&types);

    let mut funcs = FunctionSection::new();
    funcs.function(0);
    m.section(&funcs);

    let mut mems = MemorySection::new();
    mems.memory(MemoryType {
        minimum: 1,
        maximum: Some(4),
        memory64: false,
        shared: false,
        page_size_log2: None,
    });
    m.section(&mems);

    let mut exps = ExportSection::new();
    exps.export("kernel", ExportKind::Func, 0);
    m.section(&exps);

    let mut code = CodeSection::new();
    let mut f = Function::new([(1, ValType::V128)]);
    f.instruction(&Instruction::LocalGet(0));
    f.instruction(&Instruction::V128Load(MemArg {
        offset: 0,
        align: if bad_align { 5 } else { 4 },
        memory_index: 0,
    }));
    f.instruction(&Instruction::LocalGet(1));
    f.instruction(&Instruction::V128Load8x8S(MemArg {
        offset: 16,
        align: 3,
        memory_index: 0,
    }));
    let mut lanes = [0u8, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30];
    if bad_shuffle {
        lanes[7] = 32;
    }
    f.instruction(&Instruction::I8x16Shuffle(lanes));
    f.instruction(&Instruction::LocalGet(0));
    f.instruction(&Instruction::V128Load8x8U(MemArg {
        offset: 32,
        align: 3,
        memory_index: 0,
    }));
    f.instruction(&Instruction::I16x8Q15MulrSatS);
    f.instruction(&Instruction::V128Const(0x0102030405060708_090A0B0C0D0E0F10i128));
    f.instruction(&Instruction::I32x4DotI16x8S);
    f.instruction(&Instruction::LocalSet(2));
    f.instruction(&Instruction::LocalGet(0));
    f.instruction(&Instruction::LocalGet(2));
    f.instruction(&Instruction::V128Store(MemArg {
        offset: 64,
        align: 4,
        memory_index: 0,
    }));
    f.instruction(&Instruction::LocalGet(2));
    f.instruction(&Instruction::I8x16ExtractLaneS(if bad_lane { 16 } else { 3 }));
    f.instruction(&Instruction::End);
    code.function(&f);
    m.section(&code);
    m.finish()
}

fn build_bulk_passive_module(missing_datacount: bool, bad_table_elem_type: bool) -> Vec<u8> {
    let mut m = Module::new();
    let mut types = TypeSection::new();
    types.ty().function([], [ValType::I32]);
    m.section(&types);

    let mut funcs = FunctionSection::new();
    funcs.function(0);
    m.section(&funcs);

    let mut tables = TableSection::new();
    tables.table(TableType {
        element_type: if bad_table_elem_type { RefType::EXTERNREF } else { RefType::FUNCREF },
        minimum: 4,
        maximum: Some(16),
        table64: false,
        shared: false,
    });
    m.section(&tables);

    let mut mems = MemorySection::new();
    mems.memory(MemoryType {
        minimum: 1,
        maximum: Some(2),
        memory64: false,
        shared: false,
        page_size_log2: None,
    });
    m.section(&mems);

    let mut elems = ElementSection::new();
    elems.passive(Elements::Functions(alloc::borrow::Cow::Borrowed(&[0u32])));
    m.section(&elems);

    if !missing_datacount {
        m.section(&DataCountSection { count: 1 });
    }

    let mut code = CodeSection::new();
    let mut f = Function::new([]);
    f.instruction(&Instruction::I32Const(0));
    f.instruction(&Instruction::I32Const(0));
    f.instruction(&Instruction::I32Const(8));
    f.instruction(&Instruction::MemoryInit { data_index: 0, mem: 0 });
    f.instruction(&Instruction::DataDrop(0));
    f.instruction(&Instruction::I32Const(64));
    f.instruction(&Instruction::I32Const(0xAA));
    f.instruction(&Instruction::I32Const(32));
    f.instruction(&Instruction::MemoryFill(0));
    f.instruction(&Instruction::I32Const(128));
    f.instruction(&Instruction::I32Const(64));
    f.instruction(&Instruction::I32Const(32));
    f.instruction(&Instruction::MemoryCopy { dst_mem: 0, src_mem: 0 });
    f.instruction(&Instruction::I32Const(0));
    f.instruction(&Instruction::I32Const(0));
    f.instruction(&Instruction::I32Const(1));
    f.instruction(&Instruction::TableInit { elem_index: 0, table: 0 });
    f.instruction(&Instruction::ElemDrop(0));
    f.instruction(&Instruction::TableSize(0));
    f.instruction(&Instruction::End);
    code.function(&f);
    m.section(&code);

    let mut data = DataSection::new();
    data.passive(*b"GLORP_V2");
    m.section(&data);
    m.finish()
}

fn build_multivalue_signext_sat_module(bad_block_stack: bool) -> Vec<u8> {
    let mut m = Module::new();
    let mut types = TypeSection::new();
    types.ty().function([ValType::I32, ValType::F64], [ValType::I64]); // 0
    types.ty().function([], [ValType::I32, ValType::I64]);              // 1
    m.section(&types);

    let mut funcs = FunctionSection::new();
    funcs.function(0);
    m.section(&funcs);

    let mut globals = GlobalSection::new();
    globals.global(
        GlobalType {
            val_type: ValType::EXTERNREF,
            mutable: false,
            shared: false,
        },
        &ConstExpr::ref_null(wasm_encoder::HeapType::EXTERN),
    );
    m.section(&globals);

    let mut code = CodeSection::new();
    let mut f = Function::new([]);
    f.instruction(&Instruction::Block(BlockType::FunctionType(1)));
    f.instruction(&Instruction::LocalGet(0));
    f.instruction(&Instruction::I32Extend8S);
    f.instruction(&Instruction::I32Extend16S);
    f.instruction(&Instruction::LocalGet(1));
    f.instruction(&Instruction::I64TruncSatF64S);
    f.instruction(&Instruction::I64Extend32S);
    if bad_block_stack {
        f.instruction(&Instruction::Drop);
        f.instruction(&Instruction::I32Const(99)); // pushes I32 instead of I64!
    }
    f.instruction(&Instruction::End);
    f.instruction(&Instruction::Drop); // drops I64 (or wrong I32)
    f.instruction(&Instruction::Drop); // drops I32
    f.instruction(&Instruction::LocalGet(1));
    f.instruction(&Instruction::I64TruncSatF64U);
    f.instruction(&Instruction::End);
    code.function(&f);
    m.section(&code);
    m.finish()
}

pub fn build_validator_corpus() -> Vec<TestCase> {
    vec![
        TestCase { id: 1, expected_valid_wasm2: true,  bytes: build_simd_kernel_module(false, false, false) },
        TestCase { id: 2, expected_valid_wasm2: true,  bytes: build_bulk_passive_module(false, false) },
        TestCase { id: 3, expected_valid_wasm2: true,  bytes: build_multivalue_signext_sat_module(false) },
        TestCase { id: 4, expected_valid_wasm2: false, bytes: build_simd_kernel_module(true, false, false) },
        TestCase { id: 5, expected_valid_wasm2: false, bytes: build_simd_kernel_module(false, true, false) },
        TestCase { id: 6, expected_valid_wasm2: false, bytes: build_simd_kernel_module(false, false, true) },
        TestCase { id: 7, expected_valid_wasm2: false, bytes: build_bulk_passive_module(true, false) },
        TestCase { id: 8, expected_valid_wasm2: false, bytes: build_bulk_passive_module(false, true) },
        TestCase { id: 9, expected_valid_wasm2: false, bytes: build_multivalue_signext_sat_module(true) },
    ]
}
