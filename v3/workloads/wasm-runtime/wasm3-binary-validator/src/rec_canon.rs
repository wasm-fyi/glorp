//! Wasm 3.0 Iso-Recursive `rec`-Group Canonicalizer & Structural Subtyping Engine.
//!
//! Implements:
//!   1. `rec`-group well-formedness validation (strictly earlier supertypes,
//!      non-final supertype rule, structural composite subtyping).
//!   2. Canonical iso-recursive type interning: distinct `rec` groups with
//!      isomorphic structure (including intra-group recursive back/forward edges)
//!      receive the exact same `CanonId` and `rec_group_hash`.
//!   3. Complete Wasm 3.0 subtyping relation over `ValType`, `RefType`,
//!      `HeapType` (`any`/`eq`/`i31`/`struct`/`array`/`none`, `func`/`nofunc`,
//!      `extern`/`noextern`, `exn`/`noexn`), and concrete supertype chains.

use crate::types::*;
use std::collections::BTreeMap;
use xxhash_rust::xxh64::xxh64;

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum CanonHeap {
    Abstract(u8),
    RecRel(u32),
    External(u32),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct CanonRef {
    pub nullable: bool,
    pub heap: CanonHeap,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum CanonVal {
    I32,
    I64,
    F32,
    F64,
    V128,
    Ref(CanonRef),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum CanonStorage {
    I8,
    I16,
    Val(CanonVal),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct CanonField {
    pub storage: CanonStorage,
    pub mutable: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum CanonComposite {
    Func(Vec<CanonVal>, Vec<CanonVal>),
    Struct(Vec<CanonField>),
    Array(CanonField),
}

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct CanonSubType {
    pub is_final: bool,
    pub supertype: Option<CanonHeap>,
    pub composite: CanonComposite,
}

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct CanonRecGroup {
    pub members: Vec<CanonSubType>,
}

/// Canonical type table for a decoded module (with cross-rec deduplication).
pub struct TypeCanonTable {
    /// Module type index -> canonical ID
    pub type_to_canon: Vec<u32>,
    /// Module type index -> canonical supertype chain (in module indices)
    pub super_chain: Vec<Vec<u32>>,
    /// Number of unique canonical rec groups after deduplication
    pub unique_rec_groups: u32,
    /// Number of deduplicated (isomorphic) rec groups merged
    pub dedup_hits: u32,
    /// Structural hash over all canonicalized rec groups
    pub digest: u64,
}

fn abs_tag(a: AbstractHeapType) -> u8 {
    match a {
        AbstractHeapType::Func => 1,
        AbstractHeapType::Extern => 2,
        AbstractHeapType::Any => 3,
        AbstractHeapType::Eq => 4,
        AbstractHeapType::I31 => 5,
        AbstractHeapType::Struct => 6,
        AbstractHeapType::Array => 7,
        AbstractHeapType::Exn => 8,
        AbstractHeapType::None => 9,
        AbstractHeapType::NoFunc => 10,
        AbstractHeapType::NoExtern => 11,
        AbstractHeapType::NoExn => 12,
    }
}

fn canonicalize_heap(
    ht: HeapType,
    rec_start: u32,
    rec_end: u32,
    type_to_canon: &[u32],
) -> Result<CanonHeap, ValidationError> {
    match ht {
        HeapType::Abstract(a) => Ok(CanonHeap::Abstract(abs_tag(a))),
        HeapType::Concrete(idx) => {
            if idx >= rec_end {
                // Forward reference outside current rec group is illegal in Wasm 3.0!
                return Err(ValidationError::InvalidRecGroup);
            }
            if idx >= rec_start {
                Ok(CanonHeap::RecRel(idx - rec_start))
            } else {
                Ok(CanonHeap::External(type_to_canon[idx as usize]))
            }
        }
    }
}

fn canonicalize_val(
    vt: ValType,
    rec_start: u32,
    rec_end: u32,
    type_to_canon: &[u32],
) -> Result<CanonVal, ValidationError> {
    Ok(match vt {
        ValType::I32 => CanonVal::I32,
        ValType::I64 => CanonVal::I64,
        ValType::F32 => CanonVal::F32,
        ValType::F64 => CanonVal::F64,
        ValType::V128 => CanonVal::V128,
        ValType::Ref(rt) => CanonVal::Ref(CanonRef {
            nullable: rt.nullable,
            heap: canonicalize_heap(rt.heap, rec_start, rec_end, type_to_canon)?,
        }),
    })
}

fn canonicalize_field(
    ft: FieldType,
    rec_start: u32,
    rec_end: u32,
    type_to_canon: &[u32],
) -> Result<CanonField, ValidationError> {
    let storage = match ft.storage {
        StorageType::I8 => CanonStorage::I8,
        StorageType::I16 => CanonStorage::I16,
        StorageType::Val(v) => {
            CanonStorage::Val(canonicalize_val(v, rec_start, rec_end, type_to_canon)?)
        }
    };
    Ok(CanonField {
        storage,
        mutable: ft.mutable,
    })
}

impl TypeCanonTable {
    /// Validate and canonicalize all `rec` groups in `module`.
    pub fn build(module: &DecodedModule<'_>) -> Result<Self, ValidationError> {
        let total = module.types.len();
        let mut type_to_canon = vec![0u32; total];
        let mut super_chain: Vec<Vec<u32>> = vec![Vec::new(); total];
        let mut intern: BTreeMap<CanonRecGroup, u32> = BTreeMap::new();
        let mut next_canon_id: u32 = 0;
        let mut unique_rec_groups: u32 = 0;
        let mut dedup_hits: u32 = 0;
        let mut digest: u64 = 0xcbf2_9ce4_8422_2325;

        for rg in &module.rec_groups {
            let rec_start = rg.start_idx;
            let rec_end = rec_start + (rg.types.len() as u32);
            let mut members = Vec::with_capacity(rg.types.len());

            for (offset, st) in rg.types.iter().enumerate() {
                let cur_idx = rec_start + (offset as u32);
                // Supertype must be strictly earlier than cur_idx and non-final
                let canon_sup = if let Some(sup_idx) = st.supertype {
                    if sup_idx >= cur_idx {
                        return Err(ValidationError::InvalidSupertype);
                    }
                    let sup_def = &module.types[sup_idx as usize];
                    if sup_def.is_final {
                        return Err(ValidationError::InvalidSupertype);
                    }
                    let mut chain = Vec::with_capacity(super_chain[sup_idx as usize].len() + 1);
                    chain.push(sup_idx);
                    chain.extend_from_slice(&super_chain[sup_idx as usize]);
                    if chain.len() > 63 {
                        return Err(ValidationError::InvalidSupertype);
                    }
                    super_chain[cur_idx as usize] = chain;
                    Some(canonicalize_heap(
                        HeapType::Concrete(sup_idx),
                        rec_start,
                        rec_end,
                        &type_to_canon,
                    )?)
                } else {
                    None
                };

                let composite = match &st.composite {
                    CompositeType::Func(ft) => {
                        let mut ps = Vec::with_capacity(ft.params.len());
                        for &p in &ft.params {
                            ps.push(canonicalize_val(p, rec_start, rec_end, &type_to_canon)?);
                        }
                        let mut rs = Vec::with_capacity(ft.results.len());
                        for &r in &ft.results {
                            rs.push(canonicalize_val(r, rec_start, rec_end, &type_to_canon)?);
                        }
                        CanonComposite::Func(ps, rs)
                    }
                    CompositeType::Struct(fields) => {
                        let mut fs = Vec::with_capacity(fields.len());
                        for &f in fields {
                            fs.push(canonicalize_field(f, rec_start, rec_end, &type_to_canon)?);
                        }
                        CanonComposite::Struct(fs)
                    }
                    CompositeType::Array(field) => {
                        CanonComposite::Array(canonicalize_field(
                            *field,
                            rec_start,
                            rec_end,
                            &type_to_canon,
                        )?)
                    }
                };

                members.push(CanonSubType {
                    is_final: st.is_final,
                    supertype: canon_sup,
                    composite,
                });
            }

            let key = CanonRecGroup { members };
            let base_canon = if let Some(&existing) = intern.get(&key) {
                dedup_hits += 1;
                existing
            } else {
                let assigned = next_canon_id;
                next_canon_id += rg.types.len() as u32;
                unique_rec_groups += 1;
                intern.insert(key, assigned);
                assigned
            };

            for i in 0..rg.types.len() {
                let cid = base_canon + (i as u32);
                type_to_canon[(rec_start as usize) + i] = cid;
                let bytes = cid.to_le_bytes();
                digest = xxh64(&bytes, digest ^ ((rg.types.len() as u64) << 32));
            }
        }

        let table = Self {
            type_to_canon,
            super_chain,
            unique_rec_groups,
            dedup_hits,
            digest,
        };

        // Now verify structural composite subtyping for every declared supertype!
        for (idx, st) in module.types.iter().enumerate() {
            if let Some(sup_idx) = st.supertype {
                let sup = &module.types[sup_idx as usize];
                if !table.is_composite_subtype(&st.composite, &sup.composite, module) {
                    return Err(ValidationError::InvalidSubtyping);
                }
            }
            let _ = idx;
        }

        Ok(table)
    }

    /// Check if concrete type `sub_idx` is a nominal/canonical subtype of `sup_idx`.
    pub fn is_concrete_subtype(&self, sub_idx: u32, sup_idx: u32) -> bool {
        let Some(&c_sub) = self.type_to_canon.get(sub_idx as usize) else {
            return false;
        };
        let Some(&c_sup) = self.type_to_canon.get(sup_idx as usize) else {
            return false;
        };
        if c_sub == c_sup {
            return true;
        }
        if let Some(chain) = self.super_chain.get(sub_idx as usize) {
            for &anc in chain {
                if self.type_to_canon[anc as usize] == c_sup {
                    return true;
                }
            }
        }
        false
    }

    pub fn is_heap_subtype(
        &self,
        sub: HeapType,
        sup: HeapType,
        module: &DecodedModule<'_>,
    ) -> bool {
        if sub == sup {
            return true;
        }
        use AbstractHeapType::*;
        match (sub, sup) {
            // Concrete-to-concrete: canonical identity or supertype chain
            (HeapType::Concrete(a), HeapType::Concrete(b)) => self.is_concrete_subtype(a, b),
            // Concrete-to-abstract
            (HeapType::Concrete(a), HeapType::Abstract(abs)) => {
                let Some(def) = module.types.get(a as usize) else {
                    return false;
                };
                match (&def.composite, abs) {
                    (CompositeType::Func(_), Func) => true,
                    (CompositeType::Struct(_), Struct | Eq | Any) => true,
                    (CompositeType::Array(_), Array | Eq | Any) => true,
                    _ => false,
                }
            }
            // Bottom types
            (HeapType::Abstract(None), HeapType::Abstract(Any | Eq | I31 | Struct | Array)) => true,
            (HeapType::Abstract(None), HeapType::Concrete(b)) => {
                matches!(
                    module.types.get(b as usize).map(|d| &d.composite),
                    Some(CompositeType::Struct(_) | CompositeType::Array(_))
                )
            }
            (HeapType::Abstract(NoFunc), HeapType::Abstract(Func)) => true,
            (HeapType::Abstract(NoFunc), HeapType::Concrete(b)) => {
                matches!(
                    module.types.get(b as usize).map(|d| &d.composite),
                    Some(CompositeType::Func(_))
                )
            }
            (HeapType::Abstract(NoExtern), HeapType::Abstract(Extern)) => true,
            (HeapType::Abstract(NoExn), HeapType::Abstract(Exn)) => true,
            // Abstract lattice
            (HeapType::Abstract(Eq | I31 | Struct | Array), HeapType::Abstract(Any)) => true,
            (HeapType::Abstract(I31 | Struct | Array), HeapType::Abstract(Eq)) => true,
            _ => false,
        }
    }

    pub fn is_ref_subtype(&self, sub: RefType, sup: RefType, module: &DecodedModule<'_>) -> bool {
        if sub.nullable && !sup.nullable {
            return false;
        }
        self.is_heap_subtype(sub.heap, sup.heap, module)
    }

    pub fn is_val_subtype(&self, sub: ValType, sup: ValType, module: &DecodedModule<'_>) -> bool {
        match (sub, sup) {
            (ValType::Ref(a), ValType::Ref(b)) => self.is_ref_subtype(a, b, module),
            _ => sub == sup,
        }
    }

    fn is_storage_subtype(
        &self,
        sub: StorageType,
        sup: StorageType,
        module: &DecodedModule<'_>,
    ) -> bool {
        match (sub, sup) {
            (StorageType::Val(a), StorageType::Val(b)) => self.is_val_subtype(a, b, module),
            _ => sub == sup,
        }
    }

    fn is_field_subtype(&self, sub: FieldType, sup: FieldType, module: &DecodedModule<'_>) -> bool {
        if sub.mutable != sup.mutable {
            return false;
        }
        if sub.mutable {
            // Mutable fields are invariant: both directions must subtype
            self.is_storage_subtype(sub.storage, sup.storage, module)
                && self.is_storage_subtype(sup.storage, sub.storage, module)
        } else {
            // Immutable fields are covariant
            self.is_storage_subtype(sub.storage, sup.storage, module)
        }
    }

    fn is_composite_subtype(
        &self,
        sub: &CompositeType,
        sup: &CompositeType,
        module: &DecodedModule<'_>,
    ) -> bool {
        match (sub, sup) {
            (CompositeType::Struct(sf), CompositeType::Struct(pf)) => {
                if sf.len() < pf.len() {
                    return false;
                }
                for (a, b) in sf.iter().zip(pf.iter()) {
                    if !self.is_field_subtype(*a, *b, module) {
                        return false;
                    }
                }
                true
            }
            (CompositeType::Array(sa), CompositeType::Array(pa)) => {
                self.is_field_subtype(*sa, *pa, module)
            }
            (CompositeType::Func(sf), CompositeType::Func(pf)) => {
                if sf.params.len() != pf.params.len() || sf.results.len() != pf.results.len() {
                    return false;
                }
                // Contravariant in params, covariant in results
                for (&sp, &pp) in sf.params.iter().zip(pf.params.iter()) {
                    if !self.is_val_subtype(pp, sp, module) {
                        return false;
                    }
                }
                for (&sr, &pr) in sf.results.iter().zip(pf.results.iter()) {
                    if !self.is_val_subtype(sr, pr, module) {
                        return false;
                    }
                }
                true
            }
            _ => false,
        }
    }
}
