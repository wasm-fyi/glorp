extern crate alloc;

use alloc::borrow::Cow;
use alloc::collections::BTreeMap;
use alloc::format;
use alloc::string::String;
use alloc::vec;
use alloc::vec::Vec;

use wasm_encoder::{
    BlockType, CodeSection, CompositeInnerType, CompositeType, ElementSection, Elements,
    ExportKind, ExportSection, FieldType, FuncType, Function, FunctionSection, HeapType, Module,
    RefType, StorageType, StructType, SubType, TypeSection, ValType,
};
use wasmparser::{Parser as WasmParser, Payload, Validator, WasmFeatures};

use crate::ast::{BinOp, UnOp};
use crate::closure::{CcClosureFn, CcExpr, CcModule};
use crate::decision_tree::{DecisionTree, Occurrence, Step};

const ANYREF: ValType = ValType::Ref(RefType {
    nullable: true,
    heap_type: HeapType::ANY,
});

#[derive(Debug, Clone)]
pub struct WasmGcArtifact {
    pub wasm_bytes: Vec<u8>,
    pub rec_type_count: usize,
    pub func_count: usize,
    pub wasm3_valid: bool,
    pub wasm2_rejected: bool,
    pub decoded_sections: usize,
}

struct TypeLayout {
    apply_fn_ty: u32,
    clos_base_ty: u32,
    main_fn_ty: u32,
    clos_tys: Vec<u32>,
    adt_base_tys: BTreeMap<String, u32>,
    ctor_tys: BTreeMap<String, u32>,
    tuple_tys: BTreeMap<usize, u32>,
    rec_subtypes: Vec<SubType>,
}

impl TypeLayout {
    fn build(cc: &CcModule) -> Self {
        let mut subs: Vec<SubType> = Vec::new();

        // 0: $apply_fn = (func (param (ref $clos_base)) (param anyref) (result anyref))
        let apply_fn_ty = 0u32;
        let clos_base_ty = 1u32;
        let main_fn_ty = 2u32;

        let clos_base_ref = ValType::Ref(RefType {
            nullable: false,
            heap_type: HeapType::Concrete(clos_base_ty),
        });
        let apply_fn_ref = ValType::Ref(RefType {
            nullable: false,
            heap_type: HeapType::Concrete(apply_fn_ty),
        });

        subs.push(SubType {
            is_final: true,
            supertype_idx: None,
            composite_type: CompositeType {
                inner: CompositeInnerType::Func(FuncType::new(
                    [clos_base_ref, ANYREF],
                    [ANYREF],
                )),
                shared: false,
                descriptor: None,
                describes: None,
            },
        });

        // 1: $clos_base = (sub (struct (field (ref $apply_fn))))
        subs.push(SubType {
            is_final: false,
            supertype_idx: None,
            composite_type: CompositeType {
                inner: CompositeInnerType::Struct(StructType {
                    fields: vec![FieldType {
                        element_type: StorageType::Val(apply_fn_ref),
                        mutable: false,
                    }]
                    .into_boxed_slice(),
                }),
                shared: false,
                descriptor: None,
                describes: None,
            },
        });

        // 2: $main_fn = (func (result i32))
        subs.push(SubType {
            is_final: true,
            supertype_idx: None,
            composite_type: CompositeType {
                inner: CompositeInnerType::Func(FuncType::new([], [ValType::I32])),
                shared: false,
                descriptor: None,
                describes: None,
            },
        });

        // Concrete closure structs extending $clos_base
        let mut clos_tys = Vec::with_capacity(cc.closures.len());
        for cl in &cc.closures {
            let idx = subs.len() as u32;
            let mut fields = Vec::with_capacity(1 + cl.captures.len());
            fields.push(FieldType {
                element_type: StorageType::Val(apply_fn_ref),
                mutable: false,
            });
            for _ in &cl.captures {
                fields.push(FieldType {
                    element_type: StorageType::Val(ANYREF),
                    mutable: false,
                });
            }
            subs.push(SubType {
                is_final: true,
                supertype_idx: Some(clos_base_ty),
                composite_type: CompositeType {
                    inner: CompositeInnerType::Struct(StructType {
                        fields: fields.into_boxed_slice(),
                    }),
                    shared: false,
                    descriptor: None,
                    describes: None,
                },
            });
            clos_tys.push(idx);
        }

        // ADT open base structs + final constructor subtypes
        let mut adt_base_tys = BTreeMap::new();
        let mut ctor_tys = BTreeMap::new();
        for adt in &cc.adts {
            let base_idx = subs.len() as u32;
            subs.push(SubType {
                is_final: false,
                supertype_idx: None,
                composite_type: CompositeType {
                    inner: CompositeInnerType::Struct(StructType {
                        fields: vec![FieldType {
                            element_type: StorageType::Val(ValType::I32),
                            mutable: false,
                        }]
                        .into_boxed_slice(),
                    }),
                    shared: false,
                    descriptor: None,
                    describes: None,
                },
            });
            adt_base_tys.insert(adt.name.clone(), base_idx);

            for c in &adt.ctors {
                let cidx = subs.len() as u32;
                let mut fields = Vec::with_capacity(1 + c.field_types.len());
                fields.push(FieldType {
                    element_type: StorageType::Val(ValType::I32),
                    mutable: false,
                });
                for _ in &c.field_types {
                    fields.push(FieldType {
                        element_type: StorageType::Val(ANYREF),
                        mutable: false,
                    });
                }
                subs.push(SubType {
                    is_final: true,
                    supertype_idx: Some(base_idx),
                    composite_type: CompositeType {
                        inner: CompositeInnerType::Struct(StructType {
                            fields: fields.into_boxed_slice(),
                        }),
                        shared: false,
                        descriptor: None,
                        describes: None,
                    },
                });
                ctor_tys.insert(c.ctor_name.clone(), cidx);
            }
        }

        // Tuple structs
        let mut tuple_tys = BTreeMap::new();
        for &arity in &cc.tuple_arities {
            let tidx = subs.len() as u32;
            let fields: Vec<FieldType> = (0..arity)
                .map(|_| FieldType {
                    element_type: StorageType::Val(ANYREF),
                    mutable: false,
                })
                .collect();
            subs.push(SubType {
                is_final: true,
                supertype_idx: None,
                composite_type: CompositeType {
                    inner: CompositeInnerType::Struct(StructType {
                        fields: fields.into_boxed_slice(),
                    }),
                    shared: false,
                    descriptor: None,
                    describes: None,
                },
            });
            tuple_tys.insert(arity, tidx);
        }

        Self {
            apply_fn_ty,
            clos_base_ty,
            main_fn_ty,
            clos_tys,
            adt_base_tys,
            ctor_tys,
            tuple_tys,
            rec_subtypes: subs,
        }
    }
}

struct FnEmitter<'a> {
    layout: &'a TypeLayout,
    next_local: u32,
    extra_any_locals: u32,
    env: Vec<BTreeMap<String, u32>>,
    func_instructions: Vec<wasm_encoder::Instruction<'static>>,
}

impl<'a> FnEmitter<'a> {
    fn new(layout: &'a TypeLayout, param_count: u32) -> Self {
        Self {
            layout,
            next_local: param_count,
            extra_any_locals: 0,
            env: vec![BTreeMap::new()],
            func_instructions: Vec::with_capacity(128),
        }
    }

    fn alloc_any_local(&mut self) -> u32 {
        let id = self.next_local;
        self.next_local += 1;
        self.extra_any_locals += 1;
        id
    }

    fn bind(&mut self, name: String, local_idx: u32) {
        if let Some(top) = self.env.last_mut() {
            top.insert(name, local_idx);
        }
    }

    fn push_scope(&mut self) {
        let cloned = self.env.last().cloned().unwrap_or_default();
        self.env.push(cloned);
    }

    fn pop_scope(&mut self) {
        self.env.pop();
    }

    fn lookup(&self, name: &str) -> u32 {
        self.env
            .last()
            .and_then(|m| m.get(name).copied())
            .expect("variable bound in local scope")
    }

    fn push(&mut self, ins: wasm_encoder::Instruction<'static>) {
        self.func_instructions.push(ins);
    }

    fn finish(self) -> Function {
        let mut f = if self.extra_any_locals > 0 {
            Function::new([(self.extra_any_locals, ANYREF)])
        } else {
            Function::new([])
        };
        for ins in self.func_instructions {
            f.instruction(&ins);
        }
        f
    }

    fn emit_unbox_i31(&mut self) {
        use wasm_encoder::Instruction as I;
        self.push(I::RefCastNonNull(HeapType::I31));
        self.push(I::I31GetS);
    }

    fn emit_expr(&mut self, expr: &CcExpr) {
        use wasm_encoder::Instruction as I;
        match expr {
            CcExpr::Int(v) => {
                self.push(I::I32Const(*v));
                self.push(I::RefI31);
            }
            CcExpr::Bool(b) => {
                self.push(I::I32Const(if *b { 1 } else { 0 }));
                self.push(I::RefI31);
            }
            CcExpr::Local(name) => {
                let idx = self.lookup(name);
                self.push(I::LocalGet(idx));
            }
            CcExpr::SelfClos => {
                // Parameter 0 of every closure function is `(ref $clos_base)`
                self.push(I::LocalGet(0));
            }
            CcExpr::EnvGet { clos_id, slot } => {
                let cty = self.layout.clos_tys[*clos_id as usize];
                self.push(I::LocalGet(0));
                self.push(I::RefCastNonNull(HeapType::Concrete(cty)));
                self.push(I::StructGet {
                    struct_type_index: cty,
                    field_index: *slot + 1,
                });
            }
            CcExpr::MakeClosure { clos_id, captures } => {
                let cty = self.layout.clos_tys[*clos_id as usize];
                // Closure functions live at function index 0..num_closures
                self.push(I::RefFunc(*clos_id));
                for cap in captures {
                    self.emit_expr(cap);
                }
                self.push(I::StructNew(cty));
            }
            CcExpr::App(f, arg) => {
                let clos_local = self.alloc_any_local();
                let arg_local = self.alloc_any_local();
                self.emit_expr(f);
                self.push(I::LocalSet(clos_local));
                self.emit_expr(arg);
                self.push(I::LocalSet(arg_local));
                // Push (ref $clos_base), arg, then (ref $apply_fn)
                self.push(I::LocalGet(clos_local));
                self.push(I::RefCastNonNull(HeapType::Concrete(
                    self.layout.clos_base_ty,
                )));
                self.push(I::LocalGet(arg_local));
                self.push(I::LocalGet(clos_local));
                self.push(I::RefCastNonNull(HeapType::Concrete(
                    self.layout.clos_base_ty,
                )));
                self.push(I::StructGet {
                    struct_type_index: self.layout.clos_base_ty,
                    field_index: 0,
                });
                self.push(I::CallRef(self.layout.apply_fn_ty));
            }
            CcExpr::Let { name, rhs, body } => {
                self.emit_expr(rhs);
                let l = self.alloc_any_local();
                self.push(I::LocalSet(l));
                self.push_scope();
                self.bind(name.clone(), l);
                self.emit_expr(body);
                self.pop_scope();
            }
            CcExpr::If {
                cond,
                then_br,
                else_br,
            } => {
                self.emit_expr(cond);
                self.emit_unbox_i31();
                self.push(I::If(BlockType::Result(ANYREF)));
                self.emit_expr(then_br);
                self.push(I::Else);
                self.emit_expr(else_br);
                self.push(I::End);
            }
            CcExpr::BinOp { op, lhs, rhs } => match op {
                BinOp::And => {
                    self.emit_expr(lhs);
                    self.emit_unbox_i31();
                    self.push(I::If(BlockType::Result(ANYREF)));
                    self.emit_expr(rhs);
                    self.push(I::Else);
                    self.push(I::I32Const(0));
                    self.push(I::RefI31);
                    self.push(I::End);
                }
                BinOp::Or => {
                    self.emit_expr(lhs);
                    self.emit_unbox_i31();
                    self.push(I::If(BlockType::Result(ANYREF)));
                    self.push(I::I32Const(1));
                    self.push(I::RefI31);
                    self.push(I::Else);
                    self.emit_expr(rhs);
                    self.push(I::End);
                }
                _ => {
                    self.emit_expr(lhs);
                    self.emit_unbox_i31();
                    self.emit_expr(rhs);
                    self.emit_unbox_i31();
                    let op_ins = match op {
                        BinOp::Add => I::I32Add,
                        BinOp::Sub => I::I32Sub,
                        BinOp::Mul => I::I32Mul,
                        BinOp::Div => I::I32DivS,
                        BinOp::Mod => I::I32RemS,
                        BinOp::Eq => I::I32Eq,
                        BinOp::Ne => I::I32Ne,
                        BinOp::Lt => I::I32LtS,
                        BinOp::Le => I::I32LeS,
                        BinOp::Gt => I::I32GtS,
                        BinOp::Ge => I::I32GeS,
                        BinOp::And | BinOp::Or => unreachable!(),
                    };
                    self.push(op_ins);
                    self.push(I::RefI31);
                }
            },
            CcExpr::UnOp { op, arg } => match op {
                UnOp::Neg => {
                    self.push(I::I32Const(0));
                    self.emit_expr(arg);
                    self.emit_unbox_i31();
                    self.push(I::I32Sub);
                    self.push(I::RefI31);
                }
                UnOp::Not => {
                    self.emit_expr(arg);
                    self.emit_unbox_i31();
                    self.push(I::I32Eqz);
                    self.push(I::RefI31);
                }
            },
            CcExpr::Tuple(items) => {
                let tty = self.layout.tuple_tys[&items.len()];
                for it in items {
                    self.emit_expr(it);
                }
                self.push(I::StructNew(tty));
            }
            CcExpr::Ctor { ctor, tag, args, .. } => {
                let cty = self.layout.ctor_tys[ctor];
                self.push(I::I32Const(*tag as i32));
                for a in args {
                    self.emit_expr(a);
                }
                self.push(I::StructNew(cty));
            }
            CcExpr::Match {
                scrutinee,
                tree,
                arm_bodies,
            } => {
                let scrut_local = self.alloc_any_local();
                self.emit_expr(scrutinee);
                self.push(I::LocalSet(scrut_local));
                self.emit_decision_tree(scrut_local, tree, arm_bodies);
            }
        }
    }

    fn emit_occurrence(&mut self, scrut_local: u32, occ: &Occurrence) {
        use wasm_encoder::Instruction as I;
        self.push(I::LocalGet(scrut_local));
        for step in &occ.0 {
            match step {
                Step::CtorField { ctor, field_idx } => {
                    let cty = self.layout.ctor_tys[ctor];
                    self.push(I::RefCastNonNull(HeapType::Concrete(cty)));
                    self.push(I::StructGet {
                        struct_type_index: cty,
                        field_index: (*field_idx as u32) + 1,
                    });
                }
                Step::TupleField { arity, field_idx } => {
                    let tty = self.layout.tuple_tys[arity];
                    self.push(I::RefCastNonNull(HeapType::Concrete(tty)));
                    self.push(I::StructGet {
                        struct_type_index: tty,
                        field_index: *field_idx as u32,
                    });
                }
            }
        }
    }

    fn emit_decision_tree(
        &mut self,
        scrut_local: u32,
        tree: &DecisionTree,
        arm_bodies: &[CcExpr],
    ) {
        use wasm_encoder::Instruction as I;
        match tree {
            DecisionTree::Fail => {
                self.push(I::Unreachable);
            }
            DecisionTree::Leaf { arm_idx, bindings } => {
                self.push_scope();
                for (name, occ) in bindings {
                    let l = self.alloc_any_local();
                    self.emit_occurrence(scrut_local, occ);
                    self.push(I::LocalSet(l));
                    self.bind(name.clone(), l);
                }
                self.emit_expr(&arm_bodies[*arm_idx]);
                self.pop_scope();
            }
            DecisionTree::ExpandTuple { next, .. } => {
                // Tuple projection is performed on-demand via occurrences
                self.emit_decision_tree(scrut_local, next, arm_bodies);
            }
            DecisionTree::SwitchBool {
                occ,
                on_true,
                on_false,
            } => {
                self.emit_occurrence(scrut_local, occ);
                self.emit_unbox_i31();
                self.push(I::If(BlockType::Result(ANYREF)));
                self.emit_decision_tree(scrut_local, on_true, arm_bodies);
                self.push(I::Else);
                self.emit_decision_tree(scrut_local, on_false, arm_bodies);
                self.push(I::End);
            }
            DecisionTree::SwitchInt {
                occ,
                cases,
                default,
            } => {
                let val_local = self.alloc_any_local();
                self.emit_occurrence(scrut_local, occ);
                self.push(I::LocalSet(val_local));
                self.emit_int_cases(scrut_local, val_local, cases, default, arm_bodies);
            }
            DecisionTree::SwitchCtor {
                occ,
                cases,
                default,
            } => {
                let val_local = self.alloc_any_local();
                self.emit_occurrence(scrut_local, occ);
                self.push(I::LocalSet(val_local));
                self.emit_ctor_cases(
                    scrut_local,
                    val_local,
                    cases,
                    default.as_deref(),
                    arm_bodies,
                );
            }
        }
    }

    fn emit_int_cases(
        &mut self,
        scrut_local: u32,
        val_local: u32,
        cases: &[(i32, DecisionTree)],
        default: &DecisionTree,
        arm_bodies: &[CcExpr],
    ) {
        use wasm_encoder::Instruction as I;
        if cases.is_empty() {
            self.emit_decision_tree(scrut_local, default, arm_bodies);
            return;
        }
        let (lit, sub) = &cases[0];
        self.push(I::LocalGet(val_local));
        self.emit_unbox_i31();
        self.push(I::I32Const(*lit));
        self.push(I::I32Eq);
        self.push(I::If(BlockType::Result(ANYREF)));
        self.emit_decision_tree(scrut_local, sub, arm_bodies);
        self.push(I::Else);
        self.emit_int_cases(scrut_local, val_local, &cases[1..], default, arm_bodies);
        self.push(I::End);
    }

    fn emit_ctor_cases(
        &mut self,
        scrut_local: u32,
        val_local: u32,
        cases: &[(String, u32, usize, DecisionTree)],
        default: Option<&DecisionTree>,
        arm_bodies: &[CcExpr],
    ) {
        use wasm_encoder::Instruction as I;
        if cases.is_empty() {
            if let Some(d) = default {
                self.emit_decision_tree(scrut_local, d, arm_bodies);
            } else {
                self.push(I::Unreachable);
            }
            return;
        }
        if cases.len() == 1 && default.is_none() {
            // Exhaustive last constructor: no tag check needed!
            self.emit_decision_tree(scrut_local, &cases[0].3, arm_bodies);
            return;
        }
        let (cname, _tag, _arity, sub) = &cases[0];
        let cty = self.layout.ctor_tys[cname];
        self.push(I::LocalGet(val_local));
        self.push(I::RefTestNonNull(HeapType::Concrete(cty)));
        self.push(I::If(BlockType::Result(ANYREF)));
        self.emit_decision_tree(scrut_local, sub, arm_bodies);
        self.push(I::Else);
        self.emit_ctor_cases(scrut_local, val_local, &cases[1..], default, arm_bodies);
        self.push(I::End);
    }
}

pub fn emit_wasmgc_module(cc: &CcModule) -> Result<WasmGcArtifact, String> {
    let layout = TypeLayout::build(cc);
    let rec_type_count = layout.rec_subtypes.len();

    let mut types = TypeSection::new();
    types.ty().rec(layout.rec_subtypes.clone());

    let mut funcs = FunctionSection::new();
    for _ in &cc.closures {
        funcs.function(layout.apply_fn_ty);
    }
    let main_func_idx = cc.closures.len() as u32;
    funcs.function(layout.main_fn_ty);

    let mut exports = ExportSection::new();
    exports.export("main", ExportKind::Func, main_func_idx);

    // Declare all lifted closure functions in an element section so `ref.func` validates
    let mut elems = ElementSection::new();
    let clos_func_indices: Vec<u32> = (0..cc.closures.len() as u32).collect();
    if !clos_func_indices.is_empty() {
        elems.declared(Elements::Functions(Cow::Borrowed(&clos_func_indices)));
    }

    let mut code = CodeSection::new();
    for cl in &cc.closures {
        code.function(&emit_closure_fn(&layout, cl));
    }
    code.function(&emit_main_fn(&layout, &cc.main_body));

    let mut module = Module::new();
    module.section(&types);
    module.section(&funcs);
    module.section(&exports);
    if !clos_func_indices.is_empty() {
        module.section(&elems);
    }
    module.section(&code);

    let wasm_bytes = module.finish();

    // Validate the emitted Wasm 3.0 GC module using real `wasmparser::Validator`!
    let mut v3 = Validator::new_with_features(WasmFeatures::WASM3);
    v3.validate_all(&wasm_bytes)
        .map_err(|e| format!("Wasm3 validation failed on emitted GC binary: {}", e))?;

    let mut v2 = Validator::new_with_features(WasmFeatures::WASM2);
    let wasm2_rejected = v2.validate_all(&wasm_bytes).is_err();

    // Parse all payloads to verify binary section framing
    let mut decoded_sections = 0usize;
    for payload in WasmParser::new(0).parse_all(&wasm_bytes) {
        let p = payload.map_err(|e| format!("wasmparser decode error: {}", e))?;
        match p {
            Payload::TypeSection(_)
            | Payload::FunctionSection(_)
            | Payload::ExportSection(_)
            | Payload::ElementSection(_)
            | Payload::CodeSectionStart { .. } => decoded_sections += 1,
            _ => {}
        }
    }

    Ok(WasmGcArtifact {
        wasm_bytes,
        rec_type_count,
        func_count: cc.closures.len() + 1,
        wasm3_valid: true,
        wasm2_rejected,
        decoded_sections,
    })
}

fn emit_closure_fn(layout: &TypeLayout, cl: &CcClosureFn) -> Function {
    use wasm_encoder::Instruction as I;
    // Params: 0 = (ref $clos_base), 1 = arg: anyref
    let mut em = FnEmitter::new(layout, 2);
    em.bind(cl.param.clone(), 1);
    em.emit_expr(&cl.body);
    em.push(I::End);
    em.finish()
}

fn emit_main_fn(layout: &TypeLayout, main_body: &CcExpr) -> Function {
    use wasm_encoder::Instruction as I;
    let mut em = FnEmitter::new(layout, 0);
    em.emit_expr(main_body);
    em.emit_unbox_i31();
    em.push(I::End);
    em.finish()
}
