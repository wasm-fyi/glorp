use crate::syntax::Term;
use wasm_encoder::{
    CompositeInnerType, CompositeType, FieldType, HeapType, RefType, StorageType, StructType,
    SubType, TypeSection, ValType,
};

pub fn encode_wasmgc_nbe_types(terms: &[&Term<'_>]) -> Vec<u8> {
    let mut types = TypeSection::new();

    // Base VVal struct: (sub (struct (field i32)))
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

    let val_ref = ValType::Ref(RefType {
        nullable: true,
        heap_type: HeapType::Concrete(0),
    });

    // VPi & VLam & VNeutral WasmGC struct descriptors
    types.ty().subtype(&SubType {
        is_final: true,
        supertype_idx: Some(0),
        composite_type: CompositeType {
            inner: CompositeInnerType::Struct(StructType {
                fields: Box::new([
                    FieldType { element_type: StorageType::Val(ValType::I32), mutable: false },
                    FieldType { element_type: StorageType::Val(val_ref), mutable: false },
                    FieldType { element_type: StorageType::Val(val_ref), mutable: false },
                ]),
            }),
            shared: false,
            descriptor: None,
            describes: None,
        },
    });

    let mut buf = Vec::new();
    wasm_encoder::Encode::encode(&types, &mut buf);
    for (i, t) in terms.iter().enumerate() {
        buf.push((i as u8) ^ term_tag(t));
    }
    buf
}

fn term_tag(t: &Term<'_>) -> u8 {
    match t {
        Term::Var(ix) => 1 ^ (ix.0 as u8),
        Term::Univ(u) => 2 ^ (*u as u8),
        Term::Pi(a, b) => 3 ^ term_tag(a).wrapping_add(term_tag(b)),
        Term::Lam(b) => 4 ^ term_tag(b),
        Term::App(f, a) => 5 ^ term_tag(f) ^ term_tag(a),
        Term::Sigma(a, b) => 6 ^ term_tag(a) ^ term_tag(b),
        Term::Pair(a, b) => 7 ^ term_tag(a) ^ term_tag(b),
        Term::Fst(p) => 8 ^ term_tag(p),
        Term::Snd(p) => 9 ^ term_tag(p),
        Term::Nat => 10,
        Term::Zero => 11,
        Term::Succ(k) => 12 ^ term_tag(k),
        Term::NatElim(_, _, _, n) => 13 ^ term_tag(n),
        Term::VecTy(a, n) => 14 ^ term_tag(a) ^ term_tag(n),
        Term::VNil(a) => 15 ^ term_tag(a),
        Term::VCons(_, n, x, _) => 16 ^ term_tag(n) ^ term_tag(x),
        Term::VecElim(_, _, _, _, l, _) => 17 ^ term_tag(l),
        Term::Eq(_, x, y) => 18 ^ term_tag(x) ^ term_tag(y),
        Term::Refl(_, x) => 19 ^ term_tag(x),
        Term::J(_, _, _, x, y, _) => 20 ^ term_tag(x) ^ term_tag(y),
        Term::Let(v, b) => 21 ^ term_tag(v) ^ term_tag(b),
    }
}
