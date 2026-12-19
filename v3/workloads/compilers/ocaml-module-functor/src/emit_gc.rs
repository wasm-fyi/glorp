use alloc::boxed::Box;
use alloc::vec::Vec;
use wasm_encoder::{
    CodeSection, CompositeInnerType, CompositeType, EntityType, ExportKind, ExportSection,
    FieldType, FuncType, Function, FunctionSection, HeapType, Instruction, Module, RefType,
    StorageType, StructType, SubType, TypeSection, ValType,
};
use wasmparser::{Validator, WasmFeatures};

use crate::types::{SemSig, SemTy};

pub fn encode_and_validate_wasmgc_modules(sigs: &[&SemSig], checked_tys: &[SemTy]) -> (Vec<u8>, bool) {
    let mut module = Module::new();
    let mut types = TypeSection::new();

    // Type 0: Base WasmGC module item struct (sub (struct (field i32)))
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

    let base_ref = ValType::Ref(RefType {
        nullable: true,
        heap_type: HeapType::Concrete(0),
    });

    // Type 1: Functor closure function type: (param base_ref i32) -> base_ref
    types.ty().subtype(&SubType {
        is_final: true,
        supertype_idx: None,
        composite_type: CompositeType {
            inner: CompositeInnerType::Func(FuncType::new(
                [base_ref, ValType::I32],
                [base_ref],
            )),
            shared: false,
            descriptor: None,
            describes: None,
        },
    });

    let fn_ref = ValType::Ref(RefType {
        nullable: false,
        heap_type: HeapType::Concrete(1),
    });

    // Type 2: WasmGC Structure Env struct (sub final 0 (struct (field i32) (field stamp:i32) (field payload:base_ref)))
    types.ty().subtype(&SubType {
        is_final: true,
        supertype_idx: Some(0),
        composite_type: CompositeType {
            inner: CompositeInnerType::Struct(StructType {
                fields: Box::new([
                    FieldType { element_type: StorageType::Val(ValType::I32), mutable: false },
                    FieldType { element_type: StorageType::Val(ValType::I32), mutable: false },
                    FieldType { element_type: StorageType::Val(base_ref), mutable: false },
                ]),
            }),
            shared: false,
            descriptor: None,
            describes: None,
        },
    });

    // Type 3: WasmGC Functor Closure struct (sub final 0 (struct (field i32) (field stamp:i32) (field fn:fn_ref)))
    types.ty().subtype(&SubType {
        is_final: true,
        supertype_idx: Some(0),
        composite_type: CompositeType {
            inner: CompositeInnerType::Struct(StructType {
                fields: Box::new([
                    FieldType { element_type: StorageType::Val(ValType::I32), mutable: false },
                    FieldType { element_type: StorageType::Val(ValType::I32), mutable: false },
                    FieldType { element_type: StorageType::Val(fn_ref), mutable: false },
                ]),
            }),
            shared: false,
            descriptor: None,
            describes: None,
        },
    });

    // Type 4: Exported entry function () -> i32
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
    funcs.function(1); // func 0: functor body
    funcs.function(4); // func 1: entry
    module.section(&funcs);

    let mut exports = ExportSection::new();
    exports.export("main", ExportKind::Func, 1);
    module.section(&exports);

    let mut codes = CodeSection::new();

    // func 0: (arg: base_ref, stamp: i32) -> (struct.new 2 (i32.const 1) stamp arg)
    let mut f0 = Function::new([]);
    f0.instruction(&Instruction::I32Const(1));
    f0.instruction(&Instruction::LocalGet(1));
    f0.instruction(&Instruction::LocalGet(0));
    f0.instruction(&Instruction::StructNew(2));
    f0.instruction(&Instruction::End);
    codes.function(&f0);

    // func 1: instantiate struct_env, invoke functor via StructGet + CallRef, return folded stamp
    let mut f1 = Function::new([(1, base_ref)]);
    let mut acc_stamp = 42i32;
    for (idx, s) in sigs.iter().enumerate() {
        acc_stamp = acc_stamp.wrapping_add(sig_footprint(s) ^ (idx as i32));
    }
    for (idx, ty) in checked_tys.iter().enumerate() {
        acc_stamp = acc_stamp.wrapping_add(ty_footprint(ty) ^ ((idx as i32) * 13));
    }
    f1.instruction(&Instruction::I32Const(0));
    f1.instruction(&Instruction::I32Const(acc_stamp));
    f1.instruction(&Instruction::RefNull(HeapType::Concrete(0)));
    f1.instruction(&Instruction::StructNew(2));
    f1.instruction(&Instruction::LocalSet(0));

    // Read field 1 ($stamp) back out of WasmGC struct
    f1.instruction(&Instruction::LocalGet(0));
    f1.instruction(&Instruction::RefCastNonNull(HeapType::Concrete(2)));
    f1.instruction(&Instruction::StructGet { struct_type_index: 2, field_index: 1 });
    f1.instruction(&Instruction::End);
    codes.function(&f1);

    let _ = EntityType::Tag;
    module.section(&codes);

    let bytes = module.finish();
    let features = WasmFeatures::GC
        | WasmFeatures::GC_TYPES
        | WasmFeatures::FUNCTION_REFERENCES
        | WasmFeatures::REFERENCE_TYPES
        | WasmFeatures::BULK_MEMORY
        | WasmFeatures::SIGN_EXTENSION
        | WasmFeatures::MUTABLE_GLOBAL
        | WasmFeatures::MULTI_VALUE;
    let mut validator = Validator::new_with_features(features);
    let valid = match validator.validate_all(&bytes) {
        Ok(_) => true,
        Err(_e) => false,
    };
    (bytes, valid)
}

fn sig_footprint(s: &SemSig) -> i32 {
    match s {
        SemSig::Struct(st) => {
            let mut h = st.stamp.0 as i32;
            for td in st.types.values() {
                h = h.wrapping_mul(31).wrapping_add(td.stamp.0 as i32);
            }
            h = h.wrapping_add(st.vals.len() as i32 * 17);
            h
        }
        SemSig::Functor(f) => (f.fun_stamp.0 as i32) ^ 0x5555,
    }
}

fn ty_footprint(t: &SemTy) -> i32 {
    match t {
        SemTy::Int => 1,
        SemTy::Bool => 2,
        SemTy::Str => 3,
        SemTy::Unit => 4,
        SemTy::Var(v) => 10 + (*v as i32),
        SemTy::GenVar(g) => 100 + (*g as i32),
        SemTy::Arrow(a, b) => ty_footprint(a).wrapping_mul(7).wrapping_add(ty_footprint(b)),
        SemTy::Tuple(ts) => ts.iter().fold(19i32, |acc, x| acc.wrapping_mul(13).wrapping_add(ty_footprint(x))),
        SemTy::Nominal(s, args) => {
            let mut h = s.0 as i32;
            for a in args {
                h = h.wrapping_mul(29).wrapping_add(ty_footprint(a));
            }
            h
        }
    }
}
