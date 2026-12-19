extern crate alloc;

use alloc::vec;
use alloc::vec::Vec;
use wasmparser::{
    BlockType, CompositeInnerType, FuncType, Operator, Parser, Payload, RefType, ValType,
    Validator, WasmFeatures,
};

#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum LatticeVal {
    Known(ValType),
    Bottom, // Polymorphic unreachable bottom type
}

impl LatticeVal {
    fn is_num_or_vec(self) -> bool {
        match self {
            LatticeVal::Bottom => true,
            LatticeVal::Known(t) => matches!(
                t,
                ValType::I32 | ValType::I64 | ValType::F32 | ValType::F64 | ValType::V128
            ),
        }
    }

    fn unify(self, other: LatticeVal) -> Option<LatticeVal> {
        match (self, other) {
            (LatticeVal::Bottom, x) | (x, LatticeVal::Bottom) => Some(x),
            (LatticeVal::Known(a), LatticeVal::Known(b)) if a == b => Some(LatticeVal::Known(a)),
            _ => None,
        }
    }
}

#[derive(Copy, Clone, PartialEq, Eq)]
enum FrameKind {
    Func,
    Block,
    Loop,
    If,
}

struct CtrlFrame {
    kind: FrameKind,
    params: Vec<ValType>,
    results: Vec<ValType>,
    height: usize,
    unreachable: bool,
}

impl CtrlFrame {
    fn label_types(&self) -> &[ValType] {
        match self.kind {
            FrameKind::Loop => &self.params,
            _ => &self.results,
        }
    }
}

#[derive(Default, Debug)]
pub struct PolyCheckResult {
    pub wp_wasm2_ok: bool,
    pub wp_wasm1_ok: bool,
    pub lattice_ok: bool,
    pub poly_ops_seen: u32,
    pub br_table_targets_unified: u32,
    pub typed_selects_checked: u32,
    pub untyped_selects_checked: u32,
}

fn pop_val(stack: &mut Vec<LatticeVal>, frame: &CtrlFrame) -> Option<LatticeVal> {
    if stack.len() == frame.height {
        if frame.unreachable {
            Some(LatticeVal::Bottom)
        } else {
            None
        }
    } else {
        stack.pop()
    }
}

fn pop_expect(stack: &mut Vec<LatticeVal>, frame: &CtrlFrame, expected: ValType) -> bool {
    match pop_val(stack, frame) {
        Some(v) => v.unify(LatticeVal::Known(expected)).is_some(),
        None => false,
    }
}

fn pop_types(stack: &mut Vec<LatticeVal>, frame: &CtrlFrame, tys: &[ValType]) -> bool {
    for &t in tys.iter().rev() {
        if !pop_expect(stack, frame, t) {
            return false;
        }
    }
    true
}

fn resolve_block_type(bt: BlockType, types: &[FuncType]) -> Option<(Vec<ValType>, Vec<ValType>)> {
    match bt {
        BlockType::Empty => Some((Vec::new(), Vec::new())),
        BlockType::Type(vt) => Some((Vec::new(), vec![vt])),
        BlockType::FuncType(idx) => types
            .get(idx as usize)
            .map(|ft| (ft.params().to_vec(), ft.results().to_vec())),
    }
}

pub fn validate_polymorphic_module(bytes: &[u8]) -> PolyCheckResult {
    let mut res = PolyCheckResult::default();
    res.wp_wasm2_ok = Validator::new_with_features(WasmFeatures::WASM2)
        .validate_all(bytes)
        .is_ok();
    res.wp_wasm1_ok = Validator::new_with_features(WasmFeatures::WASM1)
        .validate_all(bytes)
        .is_ok();

    let mut types: Vec<FuncType> = Vec::new();
    let mut func_types: Vec<u32> = Vec::new();
    let mut table_elems: Vec<RefType> = Vec::new();
    let mut ok = true;
    let mut func_cursor = 0usize;

    for payload in Parser::new(0).parse_all(bytes) {
        let payload = match payload {
            Ok(p) => p,
            Err(_) => {
                ok = false;
                break;
            }
        };
        match payload {
            Payload::TypeSection(r) => {
                for rec in r.into_iter().flatten() {
                    for sub in rec.into_types() {
                        if let CompositeInnerType::Func(ft) = sub.composite_type.inner {
                            types.push(ft);
                        }
                    }
                }
            }
            Payload::FunctionSection(r) => {
                for ti in r.into_iter().flatten() {
                    func_types.push(ti);
                }
            }
            Payload::TableSection(r) => {
                for tb in r.into_iter().flatten() {
                    table_elems.push(tb.ty.element_type);
                }
            }
            Payload::CodeSectionEntry(body) => {
                let ti = *func_types.get(func_cursor).unwrap_or(&0) as usize;
                func_cursor += 1;
                let ft = match types.get(ti) {
                    Some(f) => f.clone(),
                    None => {
                        ok = false;
                        continue;
                    }
                };
                let mut locals: Vec<ValType> = ft.params().to_vec();
                if let Ok(lr) = body.get_locals_reader() {
                    for (cnt, vt) in lr.into_iter().flatten() {
                        for _ in 0..cnt {
                            locals.push(vt);
                        }
                    }
                }

                let mut stack: Vec<LatticeVal> = Vec::new();
                let mut frames: Vec<CtrlFrame> = vec![CtrlFrame {
                    kind: FrameKind::Func,
                    params: Vec::new(),
                    results: ft.results().to_vec(),
                    height: 0,
                    unreachable: false,
                }];

                if let Ok(mut ops) = body.get_operators_reader() {
                    while !ops.eof() && ok {
                        let op = match ops.read() {
                            Ok(o) => o,
                            Err(_) => {
                                ok = false;
                                break;
                            }
                        };
                        if frames.last().map_or(false, |f| f.unreachable) {
                            res.poly_ops_seen += 1;
                        }

                        match op {
                            Operator::Unreachable => {
                                let fr = frames.last_mut().unwrap();
                                fr.unreachable = true;
                                stack.truncate(fr.height);
                            }
                            Operator::Nop => {}
                            Operator::Block { blockty } => {
                                let Some((p, r)) = resolve_block_type(blockty, &types) else {
                                    ok = false;
                                    break;
                                };
                                let fr = frames.last().unwrap();
                                if !pop_types(&mut stack, fr, &p) {
                                    ok = false;
                                    break;
                                }
                                let h = stack.len();
                                for &pt in &p {
                                    stack.push(LatticeVal::Known(pt));
                                }
                                frames.push(CtrlFrame {
                                    kind: FrameKind::Block,
                                    params: p,
                                    results: r,
                                    height: h,
                                    unreachable: false,
                                });
                            }
                            Operator::Loop { blockty } => {
                                let Some((p, r)) = resolve_block_type(blockty, &types) else {
                                    ok = false;
                                    break;
                                };
                                let fr = frames.last().unwrap();
                                if !pop_types(&mut stack, fr, &p) {
                                    ok = false;
                                    break;
                                }
                                let h = stack.len();
                                for &pt in &p {
                                    stack.push(LatticeVal::Known(pt));
                                }
                                frames.push(CtrlFrame {
                                    kind: FrameKind::Loop,
                                    params: p,
                                    results: r,
                                    height: h,
                                    unreachable: false,
                                });
                            }
                            Operator::If { blockty } => {
                                let fr = frames.last().unwrap();
                                if !pop_expect(&mut stack, fr, ValType::I32) {
                                    ok = false;
                                    break;
                                }
                                let Some((p, r)) = resolve_block_type(blockty, &types) else {
                                    ok = false;
                                    break;
                                };
                                if !pop_types(&mut stack, fr, &p) {
                                    ok = false;
                                    break;
                                }
                                let h = stack.len();
                                for &pt in &p {
                                    stack.push(LatticeVal::Known(pt));
                                }
                                frames.push(CtrlFrame {
                                    kind: FrameKind::If,
                                    params: p,
                                    results: r,
                                    height: h,
                                    unreachable: false,
                                });
                            }
                            Operator::Else => {
                                let Some(fr) = frames.last_mut() else {
                                    ok = false;
                                    break;
                                };
                                if fr.kind != FrameKind::If {
                                    ok = false;
                                    break;
                                }
                                if !pop_types(&mut stack, fr, &fr.results) {
                                    ok = false;
                                    break;
                                }
                                if stack.len() != fr.height {
                                    ok = false;
                                    break;
                                }
                                fr.unreachable = false;
                                for &pt in &fr.params {
                                    stack.push(LatticeVal::Known(pt));
                                }
                            }
                            Operator::End => {
                                let Some(fr) = frames.pop() else {
                                    ok = false;
                                    break;
                                };
                                if !pop_types(&mut stack, &fr, &fr.results) {
                                    ok = false;
                                    break;
                                }
                                if stack.len() != fr.height {
                                    ok = false;
                                    break;
                                }
                                if !frames.is_empty() {
                                    for &rt in &fr.results {
                                        stack.push(LatticeVal::Known(rt));
                                    }
                                }
                            }
                            Operator::Br { relative_depth } => {
                                let idx = frames.len().checked_sub(1 + relative_depth as usize);
                                let Some(ti) = idx else {
                                    ok = false;
                                    break;
                                };
                                let lbl_tys = frames[ti].label_types().to_vec();
                                let cur = frames.last().unwrap();
                                if !pop_types(&mut stack, cur, &lbl_tys) {
                                    ok = false;
                                    break;
                                }
                                let cur_mut = frames.last_mut().unwrap();
                                cur_mut.unreachable = true;
                                stack.truncate(cur_mut.height);
                            }
                            Operator::BrTable { targets } => {
                                let cur = frames.last().unwrap();
                                if !pop_expect(&mut stack, cur, ValType::I32) {
                                    ok = false;
                                    break;
                                }
                                let def_lbl = targets.default();
                                let Some(def_idx) = frames.len().checked_sub(1 + def_lbl as usize) else {
                                    ok = false;
                                    break;
                                };
                                let expected_lbl = frames[def_idx].label_types().to_vec();

                                for t in targets.targets() {
                                    let Ok(lbl) = t else {
                                        ok = false;
                                        break;
                                    };
                                    let Some(tidx) = frames.len().checked_sub(1 + lbl as usize) else {
                                        ok = false;
                                        break;
                                    };
                                    let lt = frames[tidx].label_types();
                                    if lt != expected_lbl.as_slice() {
                                        ok = false;
                                        break;
                                    }
                                    res.br_table_targets_unified += 1;
                                }
                                res.br_table_targets_unified += 1;
                                if !ok || !pop_types(&mut stack, frames.last().unwrap(), &expected_lbl) {
                                    ok = false;
                                    break;
                                }
                                let cur_mut = frames.last_mut().unwrap();
                                cur_mut.unreachable = true;
                                stack.truncate(cur_mut.height);
                            }
                            Operator::Return => {
                                let ret_tys = frames[0].results.clone();
                                let cur = frames.last().unwrap();
                                if !pop_types(&mut stack, cur, &ret_tys) {
                                    ok = false;
                                    break;
                                }
                                let cur_mut = frames.last_mut().unwrap();
                                cur_mut.unreachable = true;
                                stack.truncate(cur_mut.height);
                            }
                            Operator::Select => {
                                res.untyped_selects_checked += 1;
                                let fr = frames.last().unwrap();
                                if !pop_expect(&mut stack, fr, ValType::I32) {
                                    ok = false;
                                    break;
                                }
                                let Some(t2) = pop_val(&mut stack, fr) else { ok = false; break; };
                                let Some(t1) = pop_val(&mut stack, fr) else { ok = false; break; };
                                if !t1.is_num_or_vec() || !t2.is_num_or_vec() {
                                    ok = false;
                                    break;
                                }
                                match t1.unify(t2) {
                                    Some(u) => stack.push(u),
                                    None => { ok = false; break; }
                                }
                            }
                            Operator::TypedSelect { ty } => {
                                res.typed_selects_checked += 1;
                                let fr = frames.last().unwrap();
                                if !pop_expect(&mut stack, fr, ValType::I32)
                                    || !pop_expect(&mut stack, fr, ty)
                                    || !pop_expect(&mut stack, fr, ty)
                                {
                                    ok = false;
                                    break;
                                }
                                stack.push(LatticeVal::Known(ty));
                            }
                            Operator::Drop => {
                                let fr = frames.last().unwrap();
                                if pop_val(&mut stack, fr).is_none() {
                                    ok = false;
                                    break;
                                }
                            }
                            Operator::LocalGet { local_index } => {
                                match locals.get(local_index as usize) {
                                    Some(&vt) => stack.push(LatticeVal::Known(vt)),
                                    None => { ok = false; break; }
                                }
                            }
                            Operator::I32Const { .. } => stack.push(LatticeVal::Known(ValType::I32)),
                            Operator::I64Const { .. } => stack.push(LatticeVal::Known(ValType::I64)),
                            Operator::I32Add => {
                                let fr = frames.last().unwrap();
                                if !pop_expect(&mut stack, fr, ValType::I32)
                                    || !pop_expect(&mut stack, fr, ValType::I32)
                                {
                                    ok = false;
                                    break;
                                }
                                stack.push(LatticeVal::Known(ValType::I32));
                            }
                            Operator::I64Add => {
                                let fr = frames.last().unwrap();
                                if !pop_expect(&mut stack, fr, ValType::I64)
                                    || !pop_expect(&mut stack, fr, ValType::I64)
                                {
                                    ok = false;
                                    break;
                                }
                                stack.push(LatticeVal::Known(ValType::I64));
                            }
                            Operator::I32Extend8S | Operator::I32Extend16S => {
                                let fr = frames.last().unwrap();
                                if !pop_expect(&mut stack, fr, ValType::I32) {
                                    ok = false;
                                    break;
                                }
                                stack.push(LatticeVal::Known(ValType::I32));
                            }
                            Operator::I64Extend32S => {
                                let fr = frames.last().unwrap();
                                if !pop_expect(&mut stack, fr, ValType::I64) {
                                    ok = false;
                                    break;
                                }
                                stack.push(LatticeVal::Known(ValType::I64));
                            }
                            Operator::RefNull { hty } => {
                                let Some(rt) = RefType::new(true, hty) else {
                                    ok = false;
                                    break;
                                };
                                stack.push(LatticeVal::Known(ValType::Ref(rt)));
                            }
                            Operator::RefFunc { .. } => {
                                stack.push(LatticeVal::Known(ValType::FUNCREF));
                            }
                            Operator::RefIsNull => {
                                let fr = frames.last().unwrap();
                                match pop_val(&mut stack, fr) {
                                    Some(LatticeVal::Known(ValType::Ref(_))) | Some(LatticeVal::Bottom) => {
                                        stack.push(LatticeVal::Known(ValType::I32));
                                    }
                                    _ => { ok = false; break; }
                                }
                            }
                            Operator::TableGet { table } => {
                                let Some(&et) = table_elems.get(table as usize) else {
                                    ok = false;
                                    break;
                                };
                                let fr = frames.last().unwrap();
                                if !pop_expect(&mut stack, fr, ValType::I32) {
                                    ok = false;
                                    break;
                                }
                                stack.push(LatticeVal::Known(ValType::Ref(et)));
                            }
                            Operator::TableSet { table } => {
                                let Some(&et) = table_elems.get(table as usize) else {
                                    ok = false;
                                    break;
                                };
                                let fr = frames.last().unwrap();
                                if !pop_expect(&mut stack, fr, ValType::Ref(et))
                                    || !pop_expect(&mut stack, fr, ValType::I32)
                                {
                                    ok = false;
                                    break;
                                }
                            }
                            _ => {
                                ok = false;
                                break;
                            }
                        }
                    }
                }
            }
            _ => {}
        }
    }

    res.lattice_ok = ok;
    res
}
