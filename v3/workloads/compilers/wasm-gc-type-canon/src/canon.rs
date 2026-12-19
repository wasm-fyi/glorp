use rustc_hash::FxHashMap;
use smallvec::SmallVec;
use wasmparser::{CompositeInnerType, HeapType, Parser, Payload, RefType, StorageType, ValType};
use xxhash_rust::xxh64::xxh64;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum CanonHeap {
    Func,
    Extern,
    Any,
    Eq,
    Struct,
    Array,
    I31,
    Exn,
    None,
    NoFunc,
    NoExtern,
    NoExn,
    RecSlot(u32),
    Canon(u32),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum CanonVal {
    I32,
    I64,
    F32,
    F64,
    V128,
    Ref(bool, CanonHeap),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum CanonStorage {
    I8,
    I16,
    Val(CanonVal),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct CanonField {
    pub storage: CanonStorage,
    pub mutable: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub enum CanonComposite {
    Struct(Vec<CanonField>),
    Array(CanonField),
    Func(Vec<CanonVal>, Vec<CanonVal>),
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct CanonSubType {
    pub is_final: bool,
    pub super_type: Option<CanonHeap>,
    pub composite: CanonComposite,
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct CanonRecGroup {
    pub types: Vec<CanonSubType>,
}

pub struct CanonTypeMeta {
    pub _id: u32,
    pub hash: u32,
    pub is_final: bool,
    pub super_id: Option<u32>,
    pub tin: i32,
    pub tout: i32,
    pub sub: CanonSubType,
}

pub struct CanonRegistry {
    pub rec_map: FxHashMap<CanonRecGroup, u32>,
    pub types: Vec<CanonTypeMeta>,
    pub children: Vec<SmallVec<[u32; 4]>>,
    pub total_raw_types: u32,
    pub deduplicated_types: u32,
    pub sub_checks_ok: u32,
    pub sub_checks_fail: u32,
}

impl CanonRegistry {
    pub fn new() -> Self {
        Self {
            rec_map: FxHashMap::default(),
            types: Vec::new(),
            children: Vec::new(),
            total_raw_types: 0,
            deduplicated_types: 0,
            sub_checks_ok: 0,
            sub_checks_fail: 0,
        }
    }

    fn map_heap(
        ht: HeapType,
        rec_start: u32,
        rec_len: u32,
        local_to_canon: &[u32],
    ) -> CanonHeap {
        match ht {
            HeapType::Concrete(idx) | HeapType::Exact(idx) => {
                let raw = idx.as_module_index().unwrap_or(0);
                if raw >= rec_start && raw < rec_start + rec_len {
                    CanonHeap::RecSlot(raw - rec_start)
                } else {
                    CanonHeap::Canon(local_to_canon[raw as usize])
                }
            }
            HeapType::Abstract { ty, .. } => {
                use wasmparser::AbstractHeapType::*;
                match ty {
                    Func => CanonHeap::Func,
                    Extern => CanonHeap::Extern,
                    Any => CanonHeap::Any,
                    Eq => CanonHeap::Eq,
                    Struct => CanonHeap::Struct,
                    Array => CanonHeap::Array,
                    I31 => CanonHeap::I31,
                    Exn => CanonHeap::Exn,
                    None => CanonHeap::None,
                    NoFunc => CanonHeap::NoFunc,
                    NoExtern => CanonHeap::NoExtern,
                    NoExn => CanonHeap::NoExn,
                    _ => CanonHeap::Any,
                }
            }
        }
    }

    fn map_val(
        vt: ValType,
        rec_start: u32,
        rec_len: u32,
        local_to_canon: &[u32],
    ) -> CanonVal {
        match vt {
            ValType::I32 => CanonVal::I32,
            ValType::I64 => CanonVal::I64,
            ValType::F32 => CanonVal::F32,
            ValType::F64 => CanonVal::F64,
            ValType::V128 => CanonVal::V128,
            ValType::Ref(rt) => {
                let RefType { .. } = rt;
                CanonVal::Ref(
                    rt.is_nullable(),
                    Self::map_heap(rt.heap_type(), rec_start, rec_len, local_to_canon),
                )
            }
        }
    }

    fn map_field(
        ft: &wasmparser::FieldType,
        rec_start: u32,
        rec_len: u32,
        local_to_canon: &[u32],
    ) -> CanonField {
        let storage = match ft.element_type {
            StorageType::I8 => CanonStorage::I8,
            StorageType::I16 => CanonStorage::I16,
            StorageType::Val(vt) => CanonStorage::Val(Self::map_val(vt, rec_start, rec_len, local_to_canon)),
        };
        CanonField {
            storage,
            mutable: ft.mutable,
        }
    }

    pub fn ingest_module(&mut self, bytes: &[u8]) -> Vec<u32> {
        let mut local_to_canon = Vec::new();
        for payload in Parser::new(0).parse_all(bytes) {
            if let Ok(Payload::TypeSection(reader)) = payload {
                for rec_res in reader {
                    let rec = rec_res.expect("valid rec group");
                    let raw_types: Vec<_> = rec.into_types().collect();
                    let rec_start = local_to_canon.len() as u32;
                    let rec_len = raw_types.len() as u32;
                    self.total_raw_types += rec_len;

                    let mut canon_members = Vec::with_capacity(raw_types.len());
                    for st in &raw_types {
                        let super_type = st.supertype_idx.map(|sidx| {
                            let raw = sidx.as_module_index().unwrap_or(0);
                            if raw >= rec_start && raw < rec_start + rec_len {
                                CanonHeap::RecSlot(raw - rec_start)
                            } else {
                                CanonHeap::Canon(local_to_canon[raw as usize])
                            }
                        });
                        let composite = match &st.composite_type.inner {
                            CompositeInnerType::Struct(s) => CanonComposite::Struct(
                                s.fields
                                    .iter()
                                    .map(|f| Self::map_field(f, rec_start, rec_len, &local_to_canon))
                                    .collect(),
                            ),
                            CompositeInnerType::Array(a) => CanonComposite::Array(
                                Self::map_field(&a.0, rec_start, rec_len, &local_to_canon),
                            ),
                            CompositeInnerType::Func(f) => CanonComposite::Func(
                                f.params()
                                    .iter()
                                    .map(|v| Self::map_val(*v, rec_start, rec_len, &local_to_canon))
                                    .collect(),
                                f.results()
                                    .iter()
                                    .map(|v| Self::map_val(*v, rec_start, rec_len, &local_to_canon))
                                    .collect(),
                            ),
                            _ => CanonComposite::Struct(Vec::new()),
                        };
                        canon_members.push(CanonSubType {
                            is_final: st.is_final,
                            super_type,
                            composite,
                        });
                    }

                    let group = CanonRecGroup { types: canon_members };
                    if let Some(&base_canon_id) = self.rec_map.get(&group) {
                        for k in 0..rec_len {
                            local_to_canon.push(base_canon_id + k);
                            self.deduplicated_types += 1;
                        }
                    } else {
                        let base_canon_id = self.types.len() as u32;
                        self.rec_map.insert(group.clone(), base_canon_id);
                        for (k, mut st) in group.types.into_iter().enumerate() {
                            let id = base_canon_id + k as u32;
                            Self::resolve_rec_slots(&mut st, base_canon_id);
                            let super_id = st.super_type.and_then(|sh| match sh {
                                CanonHeap::RecSlot(slot) => Some(base_canon_id + slot),
                                CanonHeap::Canon(cid) => Some(cid),
                                _ => None,
                            });
                            let h_seed = [id, if st.is_final { 1 } else { 0 }, super_id.unwrap_or(u32::MAX)];
                            let mut raw_bytes = [0u8; 12];
                            raw_bytes[0..4].copy_from_slice(&h_seed[0].to_le_bytes());
                            raw_bytes[4..8].copy_from_slice(&h_seed[1].to_le_bytes());
                            raw_bytes[8..12].copy_from_slice(&h_seed[2].to_le_bytes());
                            let h = xxh64(&raw_bytes, 0x9e3779b97f4a7c15) as u32;

                            self.types.push(CanonTypeMeta {
                                _id: id,
                                hash: h,
                                is_final: st.is_final,
                                super_id,
                                tin: 0,
                                tout: 0,
                                sub: st,
                            });
                            self.children.push(SmallVec::new());
                            local_to_canon.push(id);
                        }
                        // Build super->child links and verify structural subtype rules
                        for k in 0..rec_len {
                            let id = base_canon_id + k;
                            if let Some(sup) = self.types[id as usize].super_id {
                                self.children[sup as usize].push(id);
                                if self.verify_declared_sub(id, sup) {
                                    self.sub_checks_ok += 1;
                                } else {
                                    self.sub_checks_fail += 1;
                                }
                            }
                        }
                    }
                }
            }
        }
        local_to_canon
    }

    fn resolve_heap_slot(h: &mut CanonHeap, base: u32) {
        if let CanonHeap::RecSlot(slot) = *h {
            *h = CanonHeap::Canon(base + slot);
        }
    }

    fn resolve_val_slot(v: &mut CanonVal, base: u32) {
        if let CanonVal::Ref(_, ref mut h) = v {
            Self::resolve_heap_slot(h, base);
        }
    }

    fn resolve_rec_slots(st: &mut CanonSubType, base: u32) {
        if let Some(ref mut sh) = st.super_type {
            Self::resolve_heap_slot(sh, base);
        }
        match &mut st.composite {
            CanonComposite::Struct(fields) => {
                for f in fields.iter_mut() {
                    if let CanonStorage::Val(ref mut v) = f.storage {
                        Self::resolve_val_slot(v, base);
                    }
                }
            }
            CanonComposite::Array(f) => {
                if let CanonStorage::Val(ref mut v) = f.storage {
                    Self::resolve_val_slot(v, base);
                }
            }
            CanonComposite::Func(params, results) => {
                for p in params.iter_mut() {
                    Self::resolve_val_slot(p, base);
                }
                for r in results.iter_mut() {
                    Self::resolve_val_slot(r, base);
                }
            }
        }
    }

    fn verify_declared_sub(&self, sub_id: u32, sup_id: u32) -> bool {
        let sub = &self.types[sub_id as usize];
        let sup = &self.types[sup_id as usize];
        if sup.is_final {
            return false;
        }
        match (&sub.sub.composite, &sup.sub.composite) {
            (CanonComposite::Struct(sf), CanonComposite::Struct(tf)) => {
                if sf.len() < tf.len() {
                    return false;
                }
                for (a, b) in sf.iter().zip(tf.iter()) {
                    if a.mutable != b.mutable {
                        return false;
                    }
                    if a.mutable && a.storage != b.storage {
                        return false;
                    }
                    if !a.mutable && a.storage != b.storage {
                        return false;
                    }
                }
                true
            }
            (CanonComposite::Array(sa), CanonComposite::Array(ta)) => sa == ta,
            (CanonComposite::Func(sp, sr), CanonComposite::Func(tp, tr)) => sp == tp && sr == tr,
            _ => false,
        }
    }

    /// Compute Euler tour intervals [tin, tout] so sub <: sup is O(1)
    pub fn build_euler_tour(&mut self) {
        let mut timer: i32 = 1;
        let n = self.types.len();
        for id in 0..n {
            if self.types[id].super_id.is_none() {
                self.dfs_tour(id as u32, &mut timer);
            }
        }
    }

    fn dfs_tour(&mut self, id: u32, timer: &mut i32) {
        self.types[id as usize].tin = *timer;
        *timer += 1;
        let kids = self.children[id as usize].clone();
        for child in kids {
            self.dfs_tour(child, timer);
        }
        self.types[id as usize].tout = *timer;
        *timer += 1;
    }

    pub fn is_sub_o1(&self, sub_id: u32, sup_id: u32) -> bool {
        let a = &self.types[sub_id as usize];
        let b = &self.types[sup_id as usize];
        b.tin <= a.tin && a.tout <= b.tout
    }
}
