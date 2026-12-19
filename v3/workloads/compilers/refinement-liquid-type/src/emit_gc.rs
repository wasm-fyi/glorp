use alloc::boxed::Box;
use alloc::vec::Vec;
use wasm_encoder::{
    CodeSection, CompositeInnerType, CompositeType, ExportKind, ExportSection, FieldType,
    FuncType, Function, FunctionSection, HeapType, Instruction, Module, RefType, StorageType,
    StructType, SubType, TypeSection, ValType,
};

pub fn encode_wasmgc_liquid_predicates(records: &[[i32; 6]]) -> Vec<u8> {
    let mut module = Module::new();
    let mut types = TypeSection::new();

    // Type 0: Base predicate node
    types.ty().subtype(&SubType {
        is_final: false,
        supertype_idx: None,
        composite_type: CompositeType {
            inner: CompositeInnerType::Struct(StructType {
                fields: Box::new([FieldType {
                    element_type: StorageType::Val(ValType::I32),
                    mutable: false,
                }]),
            }),
            shared: false,
            descriptor: None,
            describes: None,
        },
    });

    let pred_ref = ValType::Ref(RefType {
        nullable: true,
        heap_type: HeapType::Concrete(0),
    });

    // Type 1: Linear inequality predicate (sub final 0)
    types.ty().subtype(&SubType {
        is_final: true,
        supertype_idx: Some(0),
        composite_type: CompositeType {
            inner: CompositeInnerType::Struct(StructType {
                fields: Box::new([
                    FieldType { element_type: StorageType::Val(ValType::I32), mutable: false },
                    FieldType { element_type: StorageType::Val(ValType::I32), mutable: false },
                    FieldType { element_type: StorageType::Val(ValType::I32), mutable: false },
                    FieldType { element_type: StorageType::Val(ValType::I32), mutable: false },
                    FieldType { element_type: StorageType::Val(pred_ref), mutable: false },
                ]),
            }),
            shared: false,
            descriptor: None,
            describes: None,
        },
    });

    // Type 2: fn () -> i32
    types.ty().subtype(&SubType {
        is_final: true,
        supertype_idx: None,
        composite_type: CompositeType {
            inner: CompositeInnerType::Func(FuncType::new([], [ValType::I32])),
            shared: false,
            descriptor: None,
            describes: None,
        },
    });

    module.section(&types);

    let mut funcs = FunctionSection::new();
    funcs.function(2);
    module.section(&funcs);

    let mut exports = ExportSection::new();
    exports.export("verify_preds", ExportKind::Func, 0);
    module.section(&exports);

    let mut codes = CodeSection::new();
    let mut f = Function::new([(1, pred_ref)]);
    f.instruction(&Instruction::RefNull(HeapType::Concrete(0)));
    f.instruction(&Instruction::LocalSet(0));
    for r in records.iter().take(16) {
        f.instruction(&Instruction::I32Const(1));
        f.instruction(&Instruction::I32Const(r[0]));
        f.instruction(&Instruction::I32Const(r[2]));
        f.instruction(&Instruction::I32Const(r[4]));
        f.instruction(&Instruction::LocalGet(0));
        f.instruction(&Instruction::StructNew(1));
        f.instruction(&Instruction::LocalSet(0));
    }
    f.instruction(&Instruction::I32Const(records.len() as i32));
    f.instruction(&Instruction::End);
    codes.function(&f);
    module.section(&codes);

    module.finish()
}
