use wasm_encoder::{
    ArrayType, CompositeInnerType, CompositeType, FieldType, FuncType, HeapType, Module, RefType,
    StorageType, StructType, SubType, TypeSection, ValType,
};

fn concrete_ref(idx: u32, nullable: bool) -> ValType {
    ValType::Ref(RefType {
        nullable,
        heap_type: HeapType::Concrete(idx),
    })
}

fn field(st: StorageType, mutable: bool) -> FieldType {
    FieldType {
        element_type: st,
        mutable,
    }
}

fn make_struct(is_final: bool, super_idx: Option<u32>, fields: Vec<FieldType>) -> SubType {
    SubType {
        is_final,
        supertype_idx: super_idx,
        composite_type: CompositeType {
            inner: CompositeInnerType::Struct(StructType {
                fields: fields.into_boxed_slice(),
            }),
            shared: false,
            descriptor: None,
            describes: None,
        },
    }
}

fn make_array(is_final: bool, super_idx: Option<u32>, elem: FieldType) -> SubType {
    SubType {
        is_final,
        supertype_idx: super_idx,
        composite_type: CompositeType {
            inner: CompositeInnerType::Array(ArrayType(elem)),
            shared: false,
            descriptor: None,
            describes: None,
        },
    }
}

fn make_func(is_final: bool, super_idx: Option<u32>, params: &[ValType], results: &[ValType]) -> SubType {
    SubType {
        is_final,
        supertype_idx: super_idx,
        composite_type: CompositeType {
            inner: CompositeInnerType::Func(FuncType::new(params.iter().copied(), results.iter().copied())),
            shared: false,
            descriptor: None,
            describes: None,
        },
    }
}

/// Build multiple WasmGC binary modules with overlapping, isomorphic, and distinct rec groups.
pub fn build_test_modules() -> Vec<Vec<u8>> {
    let mut modules = Vec::new();

    // Module A: Base AST + mutually recursive List/Node/Edge rec-group + sub/final hierarchy
    {
        let mut m = Module::new();
        let mut types = TypeSection::new();

        // Group 0 (types 0..1): mutually recursive Node <-> EdgeList
        types.ty().rec([
            make_struct(false, None, vec![
                field(StorageType::Val(ValType::I32), false),
                field(StorageType::Val(concrete_ref(1, true)), true),
            ]),
            make_struct(false, None, vec![
                field(StorageType::Val(concrete_ref(0, false)), false),
                field(StorageType::Val(concrete_ref(1, true)), true),
            ]),
        ]);

        // Type 2: TypedNode sub Node (0), adding i64 payload
        types.ty().subtype(&make_struct(false, Some(0), vec![
            field(StorageType::Val(ValType::I32), false),
            field(StorageType::Val(concrete_ref(1, true)), true),
            field(StorageType::Val(ValType::I64), false),
        ]));

        // Type 3: LeafNode sub final TypedNode (2), adding f32 weight
        types.ty().subtype(&make_struct(true, Some(2), vec![
            field(StorageType::Val(ValType::I32), false),
            field(StorageType::Val(concrete_ref(1, true)), true),
            field(StorageType::Val(ValType::I64), false),
            field(StorageType::Val(ValType::F32), false),
        ]));

        // Type 4: IntArray
        types.ty().subtype(&make_array(true, None, field(StorageType::Val(ValType::I32), true)));

        // Type 5: Visitor func ((ref null 0)) -> i32
        types.ty().subtype(&make_func(false, None, &[concrete_ref(0, true)], &[ValType::I32]));
        // Type 6: SpecializedVisitor sub final Visitor: ((ref null 0)) -> i32 (valid covariant/contravariant)
        types.ty().subtype(&make_func(true, Some(5), &[concrete_ref(0, true)], &[ValType::I32]));

        m.section(&types);
        modules.push(m.finish());
    }

    // Module B: Reordered types! Places an unrelated func type at index 0,
    // THEN defines the EXACT isomorphic Node <-> EdgeList rec-group at indices 1..2,
    // and TypedNode/LeafNode at 3..4 -> MUST canonicalize to the SAME CanonIds as Module A!
    {
        let mut m = Module::new();
        let mut types = TypeSection::new();

        // Type 0: unrelated helper () -> i64
        types.ty().subtype(&make_func(true, None, &[], &[ValType::I64]));

        // Group 1 (types 1..2): isomorphic to Module A's Group 0!
        types.ty().rec([
            make_struct(false, None, vec![
                field(StorageType::Val(ValType::I32), false),
                field(StorageType::Val(concrete_ref(2, true)), true),
            ]),
            make_struct(false, None, vec![
                field(StorageType::Val(concrete_ref(1, false)), false),
                field(StorageType::Val(concrete_ref(2, true)), true),
            ]),
        ]);

        // Type 3: isomorphic to Module A's TypedNode (2)
        types.ty().subtype(&make_struct(false, Some(1), vec![
            field(StorageType::Val(ValType::I32), false),
            field(StorageType::Val(concrete_ref(2, true)), true),
            field(StorageType::Val(ValType::I64), false),
        ]));

        // Type 4: isomorphic to Module A's LeafNode (3)
        types.ty().subtype(&make_struct(true, Some(3), vec![
            field(StorageType::Val(ValType::I32), false),
            field(StorageType::Val(concrete_ref(2, true)), true),
            field(StorageType::Val(ValType::I64), false),
            field(StorageType::Val(ValType::F32), false),
        ]));

        // Type 5: non-isomorphic! Same fields as Group 0, but singleton rec groups instead of 2-cycle?
        // Actually define a 3-type rec group Expr <-> Stmt <-> Env
        types.ty().rec([
            make_struct(false, None, vec![
                field(StorageType::Val(ValType::I32), false),
                field(StorageType::Val(concrete_ref(6, true)), false),
            ]),
            make_struct(false, None, vec![
                field(StorageType::Val(concrete_ref(5, false)), false),
                field(StorageType::Val(concrete_ref(7, true)), true),
            ]),
            make_struct(true, None, vec![
                field(StorageType::Val(concrete_ref(5, true)), true),
            ]),
        ]);

        m.section(&types);
        modules.push(m.finish());
    }

    // Module C: Procedural rec-group hierarchies across 6 modules
    for seed in 0u32..6u32 {
        let mut m = Module::new();
        let mut types = TypeSection::new();

        // Isomorphic copy of Node<->EdgeList at 0..1 on even seeds, or unrolled different rec-group size on odd
        if seed % 2 == 0 {
            types.ty().rec([
                make_struct(false, None, vec![
                    field(StorageType::Val(ValType::I32), false),
                    field(StorageType::Val(concrete_ref(1, true)), true),
                ]),
                make_struct(false, None, vec![
                    field(StorageType::Val(concrete_ref(0, false)), false),
                    field(StorageType::Val(concrete_ref(1, true)), true),
                ]),
            ]);
        } else {
            // Distinct 1-type self-recursive rec group (different iso-recursive boundary!)
            types.ty().rec([
                make_struct(false, None, vec![
                    field(StorageType::Val(ValType::I32), false),
                    field(StorageType::Val(concrete_ref(0, true)), true),
                ]),
            ]);
            types.ty().rec([
                make_struct(false, None, vec![
                    field(StorageType::Val(ValType::I32), false),
                    field(StorageType::Val(concrete_ref(1, true)), true),
                ]),
            ]);
        }

        // Deep subtype chain of length 5
        let base_idx = 2u32;
        types.ty().subtype(&make_struct(false, None, vec![
            field(StorageType::Val(ValType::I32), false),
        ]));
        for depth in 1u32..=4u32 {
            let mut fields = vec![field(StorageType::Val(ValType::I32), false)];
            for f in 1..=depth {
                let vt = match (f + seed) % 3 {
                    0 => ValType::I32,
                    1 => ValType::I64,
                    _ => ValType::F64,
                };
                fields.push(field(StorageType::Val(vt), false));
            }
            let is_final = depth == 4;
            types.ty().subtype(&make_struct(is_final, Some(base_idx + depth - 1), fields));
        }

        m.section(&types);
        modules.push(m.finish());
    }

    modules
}
