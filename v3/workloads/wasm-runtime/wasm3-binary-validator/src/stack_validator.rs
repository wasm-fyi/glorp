//! Full Wasm 3.0 Module, Constant-Expression, and Function-Body Stack Validator.
//!
//! Validates:
//!   - Iso-recursive `rec` groups & subtyping via `TypeCanonTable`
//!   - `try_table` exception handling (`catch`, `catch_ref`, `catch_all`, `catch_all_ref`, `throw`, `throw_ref`)
//!   - `memory64` & `multi-memory` loads/stores/bulk ops and alignment constraints
//!   - `0xFB` WasmGC structs, arrays, `i31`, casts, and non-nullable local initialization
//!   - Typed function references (`call_ref`) & tail calls (`return_call`, `return_call_indirect`, `return_call_ref`)
//!   - `0xFD` SIMD128 & Wasm 3.0 Relaxed-SIMD (`0x100..=0x113`)
//!   - Extended constant expressions (`i32/i64.add/sub/mul`, GC constructors)

use crate::binary::ByteReader;
use crate::rec_canon::TypeCanonTable;
use crate::types::*;
use std::collections::BTreeSet;

#[derive(Debug, Clone, Copy, Default)]
pub struct ValidationStats {
    pub types_checked: u32,
    pub unique_rec_groups: u32,
    pub dedup_rec_hits: u32,
    pub funcs_checked: u32,
    pub instrs_checked: u64,
    pub try_tables_checked: u32,
    pub gc_ops_checked: u32,
    pub mem64_ops_checked: u32,
    pub relaxed_simd_ops_checked: u32,
    pub tail_calls_checked: u32,
    pub canon_digest: u64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Operand {
    Unknown,
    Known(ValType),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum FrameKind {
    Func,
    Block,
    Loop,
    If,
    TryTable,
}

#[derive(Debug, Clone)]
struct CtrlFrame {
    kind: FrameKind,
    start_types: Vec<ValType>,
    end_types: Vec<ValType>,
    height: usize,
    unreachable: bool,
    /// Snapshot of local initialization bits on frame entry (restored at frame exit)
    init_locals_snapshot: Vec<bool>,
}

impl CtrlFrame {
    fn label_types(&self) -> &[ValType] {
        match self.kind {
            FrameKind::Loop => &self.start_types,
            _ => &self.end_types,
        }
    }
}

struct FuncValidator<'a, 'm> {
    module: &'m DecodedModule<'a>,
    canon: &'m TypeCanonTable,
    declared_funcs: &'m BTreeSet<u32>,
    locals: Vec<ValType>,
    local_init: Vec<bool>,
    operands: Vec<Operand>,
    ctrls: Vec<CtrlFrame>,
    func_results: Vec<ValType>,
    stats: &'m mut ValidationStats,
}

impl<'a, 'm> FuncValidator<'a, 'm> {
    fn push_op(&mut self, ty: ValType) {
        self.operands.push(Operand::Known(ty));
    }

    fn push_vals(&mut self, vals: &[ValType]) {
        for &v in vals {
            self.push_op(v);
        }
    }

    fn cur_frame(&self) -> Result<&CtrlFrame, ValidationError> {
        self.ctrls.last().ok_or(ValidationError::ControlStackError)
    }

    fn pop_any(&mut self) -> Result<Operand, ValidationError> {
        let frame = self.cur_frame()?;
        if self.operands.len() == frame.height {
            if frame.unreachable {
                return Ok(Operand::Unknown);
            }
            return Err(ValidationError::StackUnderflow);
        }
        Ok(self.operands.pop().unwrap())
    }

    fn pop_expect(&mut self, expected: ValType) -> Result<Operand, ValidationError> {
        let actual = self.pop_any()?;
        match actual {
            Operand::Unknown => Ok(Operand::Known(expected)),
            Operand::Known(t) => {
                if self.canon.is_val_subtype(t, expected, self.module) {
                    Ok(Operand::Known(t))
                } else {
                    Err(ValidationError::TypeMismatch)
                }
            }
        }
    }

    fn pop_vals(&mut self, expected: &[ValType]) -> Result<(), ValidationError> {
        for &e in expected.iter().rev() {
            self.pop_expect(e)?;
        }
        Ok(())
    }

    fn pop_ref(&mut self) -> Result<Option<RefType>, ValidationError> {
        let op = self.pop_any()?;
        match op {
            Operand::Unknown => Ok(None),
            Operand::Known(ValType::Ref(rt)) => Ok(Some(rt)),
            Operand::Known(_) => Err(ValidationError::TypeMismatch),
        }
    }

    fn mark_unreachable(&mut self) -> Result<(), ValidationError> {
        let frame = self
            .ctrls
            .last_mut()
            .ok_or(ValidationError::ControlStackError)?;
        self.operands.truncate(frame.height);
        frame.unreachable = true;
        Ok(())
    }

    fn push_ctrl(&mut self, kind: FrameKind, start: Vec<ValType>, end: Vec<ValType>) {
        let height = self.operands.len();
        let snap = self.local_init.clone();
        self.ctrls.push(CtrlFrame {
            kind,
            start_types: start.clone(),
            end_types: end,
            height,
            unreachable: false,
            init_locals_snapshot: snap,
        });
        self.push_vals(&start);
    }

    fn pop_ctrl(&mut self) -> Result<CtrlFrame, ValidationError> {
        let end_types = self.cur_frame()?.end_types.clone();
        self.pop_vals(&end_types)?;
        let height = self.cur_frame()?.height;
        if self.operands.len() != height {
            return Err(ValidationError::TypeMismatch);
        }
        let frame = self.ctrls.pop().unwrap();
        self.local_init = frame.init_locals_snapshot.clone();
        Ok(frame)
    }

    fn label_frame(&self, depth: u32) -> Result<&CtrlFrame, ValidationError> {
        let d = depth as usize;
        if d >= self.ctrls.len() {
            return Err(ValidationError::ControlStackError);
        }
        Ok(&self.ctrls[self.ctrls.len() - 1 - d])
    }

    fn block_sig(&self, bt: BlockType) -> Result<(Vec<ValType>, Vec<ValType>), ValidationError> {
        match bt {
            BlockType::Empty => Ok((Vec::new(), Vec::new())),
            BlockType::Val(v) => Ok((Vec::new(), vec![v])),
            BlockType::FuncType(idx) => {
                let ft = get_func_type(self.module, idx)?;
                Ok((ft.params.clone(), ft.results.clone()))
            }
        }
    }

    fn check_mem_access(
        &mut self,
        r: &mut ByteReader<'_>,
        access_bytes: u32,
    ) -> Result<MemArg, ValidationError> {
        let memories = &self.module.memories;
        let ma = r.read_mem_arg(|midx| {
            memories
                .get(midx as usize)
                .map(|m| m.memory64)
                .ok_or(ValidationError::IndexOutOfBounds)
        })?;
        if (1u64.checked_shl(ma.align).unwrap_or(u64::MAX)) > (access_bytes as u64) {
            return Err(ValidationError::InvalidAlignment);
        }
        let m = self.module.memories[ma.memory_idx as usize];
        if m.memory64 {
            self.stats.mem64_ops_checked += 1;
        }
        Ok(ma)
    }

    fn check_load(
        &mut self,
        r: &mut ByteReader<'_>,
        access_bytes: u32,
        result_ty: ValType,
    ) -> Result<(), ValidationError> {
        let ma = self.check_mem_access(r, access_bytes)?;
        let addr_ty = self.module.memories[ma.memory_idx as usize].addr_type();
        self.pop_expect(addr_ty)?;
        self.push_op(result_ty);
        Ok(())
    }

    fn check_store(
        &mut self,
        r: &mut ByteReader<'_>,
        access_bytes: u32,
        val_ty: ValType,
    ) -> Result<(), ValidationError> {
        let ma = self.check_mem_access(r, access_bytes)?;
        let addr_ty = self.module.memories[ma.memory_idx as usize].addr_type();
        self.pop_expect(val_ty)?;
        self.pop_expect(addr_ty)?;
        Ok(())
    }

    fn validate_body(&mut self, bytes: &[u8]) -> Result<(), ValidationError> {
        let mut r = ByteReader::new(bytes);
        while !self.ctrls.is_empty() {
            let op = r.read_u8()?;
            self.stats.instrs_checked += 1;
            self.step_op(op, &mut r)?;
        }
        if !r.is_eof() {
            return Err(ValidationError::TrailingBytes);
        }
        Ok(())
    }

    fn step_op(&mut self, op: u8, r: &mut ByteReader<'_>) -> Result<(), ValidationError> {
        match op {
            0x00 => self.mark_unreachable()?, // unreachable
            0x01 => {}                        // nop
            0x02 => {
                // block
                let bt = r.read_block_type()?;
                let (ps, rs) = self.block_sig(bt)?;
                self.pop_vals(&ps)?;
                self.push_ctrl(FrameKind::Block, ps, rs);
            }
            0x03 => {
                // loop
                let bt = r.read_block_type()?;
                let (ps, rs) = self.block_sig(bt)?;
                self.pop_vals(&ps)?;
                self.push_ctrl(FrameKind::Loop, ps, rs);
            }
            0x04 => {
                // if
                let bt = r.read_block_type()?;
                let (ps, rs) = self.block_sig(bt)?;
                self.pop_expect(ValType::I32)?;
                self.pop_vals(&ps)?;
                self.push_ctrl(FrameKind::If, ps, rs);
            }
            0x05 => {
                // else
                let frame = self.pop_ctrl()?;
                if frame.kind != FrameKind::If {
                    return Err(ValidationError::ControlStackError);
                }
                self.push_ctrl(FrameKind::Block, frame.start_types, frame.end_types);
            }
            0x0B => {
                // end
                let frame = self.pop_ctrl()?;
                if frame.kind == FrameKind::If && frame.start_types != frame.end_types {
                    return Err(ValidationError::TypeMismatch);
                }
                self.push_vals(&frame.end_types);
            }
            0x0C => {
                // br
                let depth = r.read_u32()?;
                let lts = self.label_frame(depth)?.label_types().to_vec();
                self.pop_vals(&lts)?;
                self.mark_unreachable()?;
            }
            0x0D => {
                // br_if
                let depth = r.read_u32()?;
                self.pop_expect(ValType::I32)?;
                let lts = self.label_frame(depth)?.label_types().to_vec();
                self.pop_vals(&lts)?;
                self.push_vals(&lts);
            }
            0x0E => {
                // br_table
                let cnt = r.read_u32()? as usize;
                let mut targets = Vec::with_capacity(cnt.min(64));
                for _ in 0..cnt {
                    targets.push(r.read_u32()?);
                }
                let default_depth = r.read_u32()?;
                self.pop_expect(ValType::I32)?;
                let default_lts = self.label_frame(default_depth)?.label_types().to_vec();
                let arity = default_lts.len();
                for &d in &targets {
                    let lts = self.label_frame(d)?.label_types().to_vec();
                    if lts.len() != arity {
                        return Err(ValidationError::TypeMismatch);
                    }
                    // Verify stack matches each target label
                    let saved = self.operands.clone();
                    self.pop_vals(&lts)?;
                    self.operands = saved;
                }
                self.pop_vals(&default_lts)?;
                self.mark_unreachable()?;
            }
            0x0F => {
                // return
                let rs = self.func_results.clone();
                self.pop_vals(&rs)?;
                self.mark_unreachable()?;
            }
            0x08 => {
                // throw tagidx
                let tidx = r.read_u32()?;
                let tag = self
                    .module
                    .tags
                    .get(tidx as usize)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                let ft = get_func_type(self.module, tag.func_type_idx)?;
                let ps = ft.params.clone();
                self.pop_vals(&ps)?;
                self.mark_unreachable()?;
            }
            0x0A => {
                // throw_ref
                self.pop_expect(ValType::Ref(RefType::EXNREF))?;
                self.mark_unreachable()?;
            }
            0x1F => {
                // try_table (Wasm 3.0 exception handling!)
                self.stats.try_tables_checked += 1;
                let bt = r.read_block_type()?;
                let (ps, rs) = self.block_sig(bt)?;
                let catch_cnt = r.read_u32()? as usize;
                let mut clauses = Vec::with_capacity(catch_cnt.min(32));
                for _ in 0..catch_cnt {
                    let kind = r.read_u8()?;
                    let clause = match kind {
                        0x00 => CatchClause::One {
                            tag: r.read_u32()?,
                            label: r.read_u32()?,
                        },
                        0x01 => CatchClause::OneRef {
                            tag: r.read_u32()?,
                            label: r.read_u32()?,
                        },
                        0x02 => CatchClause::All {
                            label: r.read_u32()?,
                        },
                        0x03 => CatchClause::AllRef {
                            label: r.read_u32()?,
                        },
                        _ => return Err(ValidationError::InvalidTryTable),
                    };
                    clauses.push(clause);
                }

                // Validate each catch clause against the enclosing control stack!
                for cl in &clauses {
                    let (expected_pushed, label_depth) = match *cl {
                        CatchClause::One { tag, label } => {
                            let td = self
                                .module
                                .tags
                                .get(tag as usize)
                                .ok_or(ValidationError::IndexOutOfBounds)?;
                            let ft = get_func_type(self.module, td.func_type_idx)?;
                            if !ft.results.is_empty() {
                                return Err(ValidationError::InvalidTryTable);
                            }
                            (ft.params.clone(), label)
                        }
                        CatchClause::OneRef { tag, label } => {
                            let td = self
                                .module
                                .tags
                                .get(tag as usize)
                                .ok_or(ValidationError::IndexOutOfBounds)?;
                            let ft = get_func_type(self.module, td.func_type_idx)?;
                            if !ft.results.is_empty() {
                                return Err(ValidationError::InvalidTryTable);
                            }
                            let mut v = ft.params.clone();
                            v.push(ValType::Ref(RefType::non_null(HeapType::Abstract(
                                AbstractHeapType::Exn,
                            ))));
                            (v, label)
                        }
                        CatchClause::All { label } => (Vec::new(), label),
                        CatchClause::AllRef { label } => (
                            vec![ValType::Ref(RefType::non_null(HeapType::Abstract(
                                AbstractHeapType::Exn,
                            )))],
                            label,
                        ),
                    };

                    let target_lts = self.label_frame(label_depth)?.label_types();
                    if expected_pushed.len() != target_lts.len() {
                        return Err(ValidationError::InvalidTryTable);
                    }
                    for (&pushed, &needed) in expected_pushed.iter().zip(target_lts.iter()) {
                        if !self.canon.is_val_subtype(pushed, needed, self.module) {
                            return Err(ValidationError::InvalidTryTable);
                        }
                    }
                }

                self.pop_vals(&ps)?;
                self.push_ctrl(FrameKind::TryTable, ps, rs);
            }
            0x10 => {
                // call
                let fidx = r.read_u32()?;
                let tidx = *self
                    .module
                    .func_type_indices
                    .get(fidx as usize)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                let ft = get_func_type(self.module, tidx)?;
                let ps = ft.params.clone();
                let rs = ft.results.clone();
                self.pop_vals(&ps)?;
                self.push_vals(&rs);
            }
            0x11 => {
                // call_indirect
                let tidx = r.read_u32()?;
                let tbl_idx = r.read_u32()?;
                let tbl = self
                    .module
                    .tables
                    .get(tbl_idx as usize)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                if !self
                    .canon
                    .is_ref_subtype(tbl.ty.elem_type, RefType::FUNCREF, self.module)
                {
                    return Err(ValidationError::TypeMismatch);
                }
                let ft = get_func_type(self.module, tidx)?;
                let ps = ft.params.clone();
                let rs = ft.results.clone();
                self.pop_expect(tbl.ty.addr_type())?;
                self.pop_vals(&ps)?;
                self.push_vals(&rs);
            }
            0x12 => {
                // return_call (Wasm 3.0 tail call)
                self.stats.tail_calls_checked += 1;
                let fidx = r.read_u32()?;
                let tidx = *self
                    .module
                    .func_type_indices
                    .get(fidx as usize)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                let ft = get_func_type(self.module, tidx)?;
                let ps = ft.params.clone();
                let rs = ft.results.clone();
                self.check_tail_results(&rs)?;
                self.pop_vals(&ps)?;
                self.mark_unreachable()?;
            }
            0x13 => {
                // return_call_indirect (Wasm 3.0 tail call)
                self.stats.tail_calls_checked += 1;
                let tidx = r.read_u32()?;
                let tbl_idx = r.read_u32()?;
                let tbl = self
                    .module
                    .tables
                    .get(tbl_idx as usize)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                if !self
                    .canon
                    .is_ref_subtype(tbl.ty.elem_type, RefType::FUNCREF, self.module)
                {
                    return Err(ValidationError::TypeMismatch);
                }
                let ft = get_func_type(self.module, tidx)?;
                let ps = ft.params.clone();
                let rs = ft.results.clone();
                self.check_tail_results(&rs)?;
                self.pop_expect(tbl.ty.addr_type())?;
                self.pop_vals(&ps)?;
                self.mark_unreachable()?;
            }
            0x14 => {
                // call_ref (Wasm 3.0 typed function reference call)
                let tidx = r.read_u32()?;
                let ft = get_func_type(self.module, tidx)?;
                let ps = ft.params.clone();
                let rs = ft.results.clone();
                self.pop_expect(ValType::Ref(RefType::nullable(HeapType::Concrete(tidx))))?;
                self.pop_vals(&ps)?;
                self.push_vals(&rs);
            }
            0x15 => {
                // return_call_ref (Wasm 3.0 typed tail call)
                self.stats.tail_calls_checked += 1;
                let tidx = r.read_u32()?;
                let ft = get_func_type(self.module, tidx)?;
                let ps = ft.params.clone();
                let rs = ft.results.clone();
                self.check_tail_results(&rs)?;
                self.pop_expect(ValType::Ref(RefType::nullable(HeapType::Concrete(tidx))))?;
                self.pop_vals(&ps)?;
                self.mark_unreachable()?;
            }
            0x1A => {
                // drop
                self.pop_any()?;
            }
            0x1B => {
                // select (numeric/vector untyped)
                self.pop_expect(ValType::I32)?;
                let t2 = self.pop_any()?;
                let t1 = self.pop_any()?;
                let res = match (t1, t2) {
                    (Operand::Unknown, Operand::Unknown) => Operand::Unknown,
                    (Operand::Known(t), Operand::Unknown) | (Operand::Unknown, Operand::Known(t)) => {
                        if matches!(t, ValType::Ref(_)) {
                            return Err(ValidationError::TypeMismatch);
                        }
                        Operand::Known(t)
                    }
                    (Operand::Known(a), Operand::Known(b)) => {
                        if a != b || matches!(a, ValType::Ref(_)) {
                            return Err(ValidationError::TypeMismatch);
                        }
                        Operand::Known(a)
                    }
                };
                self.operands.push(res);
            }
            0x1C => {
                // typed select
                let cnt = r.read_u32()?;
                if cnt != 1 {
                    return Err(ValidationError::TypeMismatch);
                }
                let ty = r.read_val_type()?;
                self.pop_expect(ValType::I32)?;
                self.pop_expect(ty)?;
                self.pop_expect(ty)?;
                self.push_op(ty);
            }
            0x20 => {
                // local.get (enforce definite initialization for non-nullable ref locals!)
                let idx = r.read_u32()? as usize;
                let ty = *self
                    .locals
                    .get(idx)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                if !self.local_init[idx] {
                    return Err(ValidationError::UninitializedLocal);
                }
                self.push_op(ty);
            }
            0x21 => {
                // local.set
                let idx = r.read_u32()? as usize;
                let ty = *self
                    .locals
                    .get(idx)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                self.pop_expect(ty)?;
                self.local_init[idx] = true;
            }
            0x22 => {
                // local.tee
                let idx = r.read_u32()? as usize;
                let ty = *self
                    .locals
                    .get(idx)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                self.pop_expect(ty)?;
                self.local_init[idx] = true;
                self.push_op(ty);
            }
            0x23 => {
                // global.get
                let idx = r.read_u32()? as usize;
                let g = self
                    .module
                    .globals
                    .get(idx)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                self.push_op(g.ty.val_type);
            }
            0x24 => {
                // global.set
                let idx = r.read_u32()? as usize;
                let g = self
                    .module
                    .globals
                    .get(idx)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                if !g.ty.mutable {
                    return Err(ValidationError::TypeMismatch);
                }
                let vt = g.ty.val_type;
                self.pop_expect(vt)?;
            }
            0x25 => {
                // table.get
                let idx = r.read_u32()? as usize;
                let tbl = self
                    .module
                    .tables
                    .get(idx)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                let at = tbl.ty.addr_type();
                let et = ValType::Ref(tbl.ty.elem_type);
                self.pop_expect(at)?;
                self.push_op(et);
            }
            0x26 => {
                // table.set
                let idx = r.read_u32()? as usize;
                let tbl = self
                    .module
                    .tables
                    .get(idx)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                let at = tbl.ty.addr_type();
                let et = ValType::Ref(tbl.ty.elem_type);
                self.pop_expect(et)?;
                self.pop_expect(at)?;
            }
            // Loads (multi-memory + memory64 aware)
            0x28 => self.check_load(r, 4, ValType::I32)?,
            0x29 => self.check_load(r, 8, ValType::I64)?,
            0x2A => self.check_load(r, 4, ValType::F32)?,
            0x2B => self.check_load(r, 8, ValType::F64)?,
            0x2C | 0x2D => self.check_load(r, 1, ValType::I32)?,
            0x2E | 0x2F => self.check_load(r, 2, ValType::I32)?,
            0x30 | 0x31 => self.check_load(r, 1, ValType::I64)?,
            0x32 | 0x33 => self.check_load(r, 2, ValType::I64)?,
            0x34 | 0x35 => self.check_load(r, 4, ValType::I64)?,
            // Stores (multi-memory + memory64 aware)
            0x36 => self.check_store(r, 4, ValType::I32)?,
            0x37 => self.check_store(r, 8, ValType::I64)?,
            0x38 => self.check_store(r, 4, ValType::F32)?,
            0x39 => self.check_store(r, 8, ValType::F64)?,
            0x3A => self.check_store(r, 1, ValType::I32)?,
            0x3B => self.check_store(r, 2, ValType::I32)?,
            0x3C => self.check_store(r, 1, ValType::I64)?,
            0x3D => self.check_store(r, 2, ValType::I64)?,
            0x3E => self.check_store(r, 4, ValType::I64)?,
            0x3F => {
                // memory.size
                let midx = r.read_u32()? as usize;
                let m = *self
                    .module
                    .memories
                    .get(midx)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                if m.memory64 {
                    self.stats.mem64_ops_checked += 1;
                }
                self.push_op(m.addr_type());
            }
            0x40 => {
                // memory.grow
                let midx = r.read_u32()? as usize;
                let m = *self
                    .module
                    .memories
                    .get(midx)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                if m.memory64 {
                    self.stats.mem64_ops_checked += 1;
                }
                let at = m.addr_type();
                self.pop_expect(at)?;
                self.push_op(at);
            }
            // Constants
            0x41 => {
                let _ = r.read_i32()?;
                self.push_op(ValType::I32);
            }
            0x42 => {
                let _ = r.read_i64()?;
                self.push_op(ValType::I64);
            }
            0x43 => {
                let _ = r.read_bytes(4)?;
                self.push_op(ValType::F32);
            }
            0x44 => {
                let _ = r.read_bytes(8)?;
                self.push_op(ValType::F64);
            }
            // i32 test / relops
            0x45 => {
                self.pop_expect(ValType::I32)?;
                self.push_op(ValType::I32);
            }
            0x46..=0x4F => {
                self.pop_expect(ValType::I32)?;
                self.pop_expect(ValType::I32)?;
                self.push_op(ValType::I32);
            }
            // i64 test / relops
            0x50 => {
                self.pop_expect(ValType::I64)?;
                self.push_op(ValType::I32);
            }
            0x51..=0x5A => {
                self.pop_expect(ValType::I64)?;
                self.pop_expect(ValType::I64)?;
                self.push_op(ValType::I32);
            }
            // f32 relops
            0x5B..=0x60 => {
                self.pop_expect(ValType::F32)?;
                self.pop_expect(ValType::F32)?;
                self.push_op(ValType::I32);
            }
            // f64 relops
            0x61..=0x66 => {
                self.pop_expect(ValType::F64)?;
                self.pop_expect(ValType::F64)?;
                self.push_op(ValType::I32);
            }
            // i32 unary / binary
            0x67..=0x69 | 0xC0 | 0xC1 => {
                self.pop_expect(ValType::I32)?;
                self.push_op(ValType::I32);
            }
            0x6A..=0x78 => {
                self.pop_expect(ValType::I32)?;
                self.pop_expect(ValType::I32)?;
                self.push_op(ValType::I32);
            }
            // i64 unary / binary
            0x79..=0x7B | 0xC2..=0xC4 => {
                self.pop_expect(ValType::I64)?;
                self.push_op(ValType::I64);
            }
            0x7C..=0x8A => {
                self.pop_expect(ValType::I64)?;
                self.pop_expect(ValType::I64)?;
                self.push_op(ValType::I64);
            }
            // f32 unary / binary
            0x8B..=0x91 => {
                self.pop_expect(ValType::F32)?;
                self.push_op(ValType::F32);
            }
            0x92..=0x98 => {
                self.pop_expect(ValType::F32)?;
                self.pop_expect(ValType::F32)?;
                self.push_op(ValType::F32);
            }
            // f64 unary / binary
            0x99..=0x9F => {
                self.pop_expect(ValType::F64)?;
                self.push_op(ValType::F64);
            }
            0xA0..=0xA6 => {
                self.pop_expect(ValType::F64)?;
                self.pop_expect(ValType::F64)?;
                self.push_op(ValType::F64);
            }
            // Conversions
            0xA7 => {
                self.pop_expect(ValType::I64)?;
                self.push_op(ValType::I32);
            }
            0xA8 | 0xA9 | 0xBC => {
                self.pop_expect(ValType::F32)?;
                self.push_op(ValType::I32);
            }
            0xAA | 0xAB => {
                self.pop_expect(ValType::F64)?;
                self.push_op(ValType::I32);
            }
            0xAC | 0xAD => {
                self.pop_expect(ValType::I32)?;
                self.push_op(ValType::I64);
            }
            0xAE | 0xAF => {
                self.pop_expect(ValType::F32)?;
                self.push_op(ValType::I64);
            }
            0xB0 | 0xB1 | 0xBD => {
                self.pop_expect(ValType::F64)?;
                self.push_op(ValType::I64);
            }
            0xB2 | 0xB3 | 0xBE => {
                self.pop_expect(ValType::I32)?;
                self.push_op(ValType::F32);
            }
            0xB4 | 0xB5 => {
                self.pop_expect(ValType::I64)?;
                self.push_op(ValType::F32);
            }
            0xB6 => {
                self.pop_expect(ValType::F64)?;
                self.push_op(ValType::F32);
            }
            0xB7 | 0xB8 => {
                self.pop_expect(ValType::I32)?;
                self.push_op(ValType::F64);
            }
            0xB9 | 0xBA | 0xBF => {
                self.pop_expect(ValType::I64)?;
                self.push_op(ValType::F64);
            }
            0xBB => {
                self.pop_expect(ValType::F32)?;
                self.push_op(ValType::F64);
            }
            // Reference instructions
            0xD0 => {
                // ref.null ht
                let ht = r.read_heap_type()?;
                validate_heap_type(self.module, ht)?;
                self.push_op(ValType::Ref(RefType::nullable(ht)));
            }
            0xD1 => {
                // ref.is_null
                let _ = self.pop_ref()?;
                self.push_op(ValType::I32);
            }
            0xD2 => {
                // ref.func
                let fidx = r.read_u32()?;
                if !self.declared_funcs.contains(&fidx) {
                    return Err(ValidationError::IndexOutOfBounds);
                }
                let tidx = *self
                    .module
                    .func_type_indices
                    .get(fidx as usize)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                self.push_op(ValType::Ref(RefType::non_null(HeapType::Concrete(tidx))));
            }
            0xD3 => {
                // ref.eq
                self.pop_expect(ValType::Ref(RefType::EQREF))?;
                self.pop_expect(ValType::Ref(RefType::EQREF))?;
                self.push_op(ValType::I32);
            }
            0xD4 => {
                // ref.as_non_null
                let rt = self.pop_ref()?;
                if let Some(rty) = rt {
                    self.push_op(ValType::Ref(RefType::non_null(rty.heap)));
                } else {
                    self.operands.push(Operand::Unknown);
                }
            }
            0xD5 => {
                // br_on_null
                let depth = r.read_u32()?;
                let rt = self.pop_ref()?;
                let lts = self.label_frame(depth)?.label_types().to_vec();
                self.pop_vals(&lts)?;
                self.push_vals(&lts);
                if let Some(rty) = rt {
                    self.push_op(ValType::Ref(RefType::non_null(rty.heap)));
                } else {
                    self.operands.push(Operand::Unknown);
                }
            }
            0xD6 => {
                // br_on_non_null
                let depth = r.read_u32()?;
                let rt = self.pop_ref()?;
                let lts = self.label_frame(depth)?.label_types().to_vec();
                if lts.is_empty() {
                    return Err(ValidationError::TypeMismatch);
                }
                let Some(ValType::Ref(target_ref)) = lts.last().copied() else {
                    return Err(ValidationError::TypeMismatch);
                };
                if let Some(rty) = rt {
                    let nn = RefType::non_null(rty.heap);
                    if !self.canon.is_ref_subtype(nn, target_ref, self.module) {
                        return Err(ValidationError::TypeMismatch);
                    }
                }
                self.pop_vals(&lts[..lts.len() - 1])?;
                self.push_vals(&lts[..lts.len() - 1]);
            }
            0xFB => self.step_gc_op(r)?,
            0xFC => self.step_fc_op(r)?,
            0xFD => self.step_simd_op(r)?,
            _ => return Err(ValidationError::InvalidOpcode),
        }
        Ok(())
    }

    fn check_tail_results(&self, callee_results: &[ValType]) -> Result<(), ValidationError> {
        if callee_results.len() != self.func_results.len() {
            return Err(ValidationError::TypeMismatch);
        }
        for (&cr, &fr) in callee_results.iter().zip(self.func_results.iter()) {
            if !self.canon.is_val_subtype(cr, fr, self.module) {
                return Err(ValidationError::TypeMismatch);
            }
        }
        Ok(())
    }

    fn step_gc_op(&mut self, r: &mut ByteReader<'_>) -> Result<(), ValidationError> {
        self.stats.gc_ops_checked += 1;
        let sub = r.read_u32()?;
        match sub {
            0 => {
                // struct.new
                let tidx = r.read_u32()?;
                let fields = get_struct_fields(self.module, tidx)?.to_vec();
                for f in fields.iter().rev() {
                    self.pop_expect(f.storage.unpack())?;
                }
                self.push_op(ValType::Ref(RefType::non_null(HeapType::Concrete(tidx))));
            }
            1 => {
                // struct.new_default
                let tidx = r.read_u32()?;
                let fields = get_struct_fields(self.module, tidx)?;
                if !fields.iter().all(|f| f.storage.is_defaultable()) {
                    return Err(ValidationError::TypeMismatch);
                }
                self.push_op(ValType::Ref(RefType::non_null(HeapType::Concrete(tidx))));
            }
            2 | 3 | 4 => {
                // struct.get (2), struct.get_s (3), struct.get_u (4)
                let tidx = r.read_u32()?;
                let fidx = r.read_u32()? as usize;
                let fields = get_struct_fields(self.module, tidx)?;
                let field = *fields.get(fidx).ok_or(ValidationError::IndexOutOfBounds)?;
                if (sub == 2 && field.storage.is_packed())
                    || (sub != 2 && !field.storage.is_packed())
                {
                    return Err(ValidationError::TypeMismatch);
                }
                self.pop_expect(ValType::Ref(RefType::nullable(HeapType::Concrete(tidx))))?;
                self.push_op(field.storage.unpack());
            }
            5 => {
                // struct.set
                let tidx = r.read_u32()?;
                let fidx = r.read_u32()? as usize;
                let fields = get_struct_fields(self.module, tidx)?;
                let field = *fields.get(fidx).ok_or(ValidationError::IndexOutOfBounds)?;
                if !field.mutable {
                    return Err(ValidationError::TypeMismatch);
                }
                self.pop_expect(field.storage.unpack())?;
                self.pop_expect(ValType::Ref(RefType::nullable(HeapType::Concrete(tidx))))?;
            }
            6 => {
                // array.new
                let tidx = r.read_u32()?;
                let field = get_array_field(self.module, tidx)?;
                self.pop_expect(ValType::I32)?;
                self.pop_expect(field.storage.unpack())?;
                self.push_op(ValType::Ref(RefType::non_null(HeapType::Concrete(tidx))));
            }
            7 => {
                // array.new_default
                let tidx = r.read_u32()?;
                let field = get_array_field(self.module, tidx)?;
                if !field.storage.is_defaultable() {
                    return Err(ValidationError::TypeMismatch);
                }
                self.pop_expect(ValType::I32)?;
                self.push_op(ValType::Ref(RefType::non_null(HeapType::Concrete(tidx))));
            }
            8 => {
                // array.new_fixed
                let tidx = r.read_u32()?;
                let len = r.read_u32()?;
                let field = get_array_field(self.module, tidx)?;
                let elem_ty = field.storage.unpack();
                for _ in 0..len {
                    self.pop_expect(elem_ty)?;
                }
                self.push_op(ValType::Ref(RefType::non_null(HeapType::Concrete(tidx))));
            }
            11 | 12 | 13 => {
                // array.get (11), array.get_s (12), array.get_u (13)
                let tidx = r.read_u32()?;
                let field = get_array_field(self.module, tidx)?;
                if (sub == 11 && field.storage.is_packed())
                    || (sub != 11 && !field.storage.is_packed())
                {
                    return Err(ValidationError::TypeMismatch);
                }
                self.pop_expect(ValType::I32)?;
                self.pop_expect(ValType::Ref(RefType::nullable(HeapType::Concrete(tidx))))?;
                self.push_op(field.storage.unpack());
            }
            14 => {
                // array.set
                let tidx = r.read_u32()?;
                let field = get_array_field(self.module, tidx)?;
                if !field.mutable {
                    return Err(ValidationError::TypeMismatch);
                }
                self.pop_expect(field.storage.unpack())?;
                self.pop_expect(ValType::I32)?;
                self.pop_expect(ValType::Ref(RefType::nullable(HeapType::Concrete(tidx))))?;
            }
            15 => {
                // array.len
                self.pop_expect(ValType::Ref(RefType::ARRAYREF))?;
                self.push_op(ValType::I32);
            }
            16 => {
                // array.fill
                let tidx = r.read_u32()?;
                let field = get_array_field(self.module, tidx)?;
                if !field.mutable {
                    return Err(ValidationError::TypeMismatch);
                }
                self.pop_expect(ValType::I32)?;
                self.pop_expect(field.storage.unpack())?;
                self.pop_expect(ValType::I32)?;
                self.pop_expect(ValType::Ref(RefType::nullable(HeapType::Concrete(tidx))))?;
            }
            17 => {
                // array.copy
                let dst_tidx = r.read_u32()?;
                let src_tidx = r.read_u32()?;
                let dst_f = get_array_field(self.module, dst_tidx)?;
                let src_f = get_array_field(self.module, src_tidx)?;
                if !dst_f.mutable {
                    return Err(ValidationError::TypeMismatch);
                }
                match (src_f.storage, dst_f.storage) {
                    (StorageType::Val(sv), StorageType::Val(dv)) => {
                        if !self.canon.is_val_subtype(sv, dv, self.module) {
                            return Err(ValidationError::TypeMismatch);
                        }
                    }
                    (a, b) if a == b => {}
                    _ => return Err(ValidationError::TypeMismatch),
                }
                self.pop_expect(ValType::I32)?;
                self.pop_expect(ValType::I32)?;
                self.pop_expect(ValType::Ref(RefType::nullable(HeapType::Concrete(
                    src_tidx,
                ))))?;
                self.pop_expect(ValType::I32)?;
                self.pop_expect(ValType::Ref(RefType::nullable(HeapType::Concrete(
                    dst_tidx,
                ))))?;
            }
            20 | 21 => {
                // ref.test (20), ref.test_null (21)
                let ht = r.read_heap_type()?;
                validate_heap_type(self.module, ht)?;
                let top = top_heap_type(self.module, ht)?;
                self.pop_expect(ValType::Ref(RefType::nullable(top)))?;
                self.push_op(ValType::I32);
            }
            22 | 23 => {
                // ref.cast (22), ref.cast_null (23)
                let ht = r.read_heap_type()?;
                validate_heap_type(self.module, ht)?;
                let top = top_heap_type(self.module, ht)?;
                self.pop_expect(ValType::Ref(RefType::nullable(top)))?;
                self.push_op(ValType::Ref(RefType {
                    nullable: sub == 23,
                    heap: ht,
                }));
            }
            24 | 25 => {
                // br_on_cast (24), br_on_cast_fail (25)
                let flags = r.read_u8()?;
                if flags > 3 {
                    return Err(ValidationError::InvalidOpcode);
                }
                let depth = r.read_u32()?;
                let ht1 = r.read_heap_type()?;
                let ht2 = r.read_heap_type()?;
                validate_heap_type(self.module, ht1)?;
                validate_heap_type(self.module, ht2)?;
                let rt1 = RefType {
                    nullable: (flags & 1) != 0,
                    heap: ht1,
                };
                let rt2 = RefType {
                    nullable: (flags & 2) != 0,
                    heap: ht2,
                };
                if !self.canon.is_ref_subtype(rt2, rt1, self.module) {
                    return Err(ValidationError::TypeMismatch);
                }
                let lts = self.label_frame(depth)?.label_types().to_vec();
                if lts.is_empty() {
                    return Err(ValidationError::TypeMismatch);
                }
                let Some(ValType::Ref(target_ref)) = lts.last().copied() else {
                    return Err(ValidationError::TypeMismatch);
                };
                let (branch_rt, fallthrough_rt) = if sub == 24 {
                    (
                        rt2,
                        RefType {
                            nullable: rt1.nullable && !rt2.nullable,
                            heap: rt1.heap,
                        },
                    )
                } else {
                    (
                        RefType {
                            nullable: rt1.nullable && !rt2.nullable,
                            heap: rt1.heap,
                        },
                        rt2,
                    )
                };
                if !self.canon.is_ref_subtype(branch_rt, target_ref, self.module) {
                    return Err(ValidationError::TypeMismatch);
                }
                self.pop_expect(ValType::Ref(rt1))?;
                self.pop_vals(&lts[..lts.len() - 1])?;
                self.push_vals(&lts[..lts.len() - 1]);
                self.push_op(ValType::Ref(fallthrough_rt));
            }
            26 => {
                // any.convert_extern
                let rt = self.pop_ref()?;
                let nullable = rt.map(|x| x.nullable).unwrap_or(true);
                if let Some(x) = rt {
                    if !self
                        .canon
                        .is_ref_subtype(x, RefType::EXTERNREF, self.module)
                    {
                        return Err(ValidationError::TypeMismatch);
                    }
                }
                self.push_op(ValType::Ref(RefType {
                    nullable,
                    heap: HeapType::Abstract(AbstractHeapType::Any),
                }));
            }
            27 => {
                // extern.convert_any
                let rt = self.pop_ref()?;
                let nullable = rt.map(|x| x.nullable).unwrap_or(true);
                if let Some(x) = rt {
                    if !self.canon.is_ref_subtype(x, RefType::ANYREF, self.module) {
                        return Err(ValidationError::TypeMismatch);
                    }
                }
                self.push_op(ValType::Ref(RefType {
                    nullable,
                    heap: HeapType::Abstract(AbstractHeapType::Extern),
                }));
            }
            28 => {
                // ref.i31
                self.pop_expect(ValType::I32)?;
                self.push_op(ValType::Ref(RefType::non_null(HeapType::Abstract(
                    AbstractHeapType::I31,
                ))));
            }
            29 | 30 => {
                // i31.get_s / i31.get_u
                self.pop_expect(ValType::Ref(RefType::I31REF))?;
                self.push_op(ValType::I32);
            }
            _ => return Err(ValidationError::InvalidOpcode),
        }
        Ok(())
    }

    fn step_fc_op(&mut self, r: &mut ByteReader<'_>) -> Result<(), ValidationError> {
        let sub = r.read_u32()?;
        match sub {
            0 | 1 => {
                self.pop_expect(ValType::F32)?;
                self.push_op(ValType::I32);
            }
            2 | 3 => {
                self.pop_expect(ValType::F64)?;
                self.push_op(ValType::I32);
            }
            4 | 5 => {
                self.pop_expect(ValType::F32)?;
                self.push_op(ValType::I64);
            }
            6 | 7 => {
                self.pop_expect(ValType::F64)?;
                self.push_op(ValType::I64);
            }
            8 => {
                // memory.init dataidx memidx
                let didx = r.read_u32()? as usize;
                let midx = r.read_u32()? as usize;
                let dc = self.module.data_count.ok_or(ValidationError::CountMismatch)? as usize;
                if didx >= dc {
                    return Err(ValidationError::IndexOutOfBounds);
                }
                let m = *self
                    .module
                    .memories
                    .get(midx)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                if m.memory64 {
                    self.stats.mem64_ops_checked += 1;
                }
                self.pop_expect(ValType::I32)?;
                self.pop_expect(ValType::I32)?;
                self.pop_expect(m.addr_type())?;
            }
            9 => {
                // data.drop
                let didx = r.read_u32()? as usize;
                let dc = self.module.data_count.ok_or(ValidationError::CountMismatch)? as usize;
                if didx >= dc {
                    return Err(ValidationError::IndexOutOfBounds);
                }
            }
            10 => {
                // memory.copy dst_mem src_mem (multi-memory + memory64!)
                let dst_m = r.read_u32()? as usize;
                let src_m = r.read_u32()? as usize;
                let dm = *self
                    .module
                    .memories
                    .get(dst_m)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                let sm = *self
                    .module
                    .memories
                    .get(src_m)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                if dm.memory64 || sm.memory64 {
                    self.stats.mem64_ops_checked += 1;
                }
                // Length type is i64 only if BOTH memories are memory64, else i32
                let len_ty = if dm.memory64 && sm.memory64 {
                    ValType::I64
                } else {
                    ValType::I32
                };
                self.pop_expect(len_ty)?;
                self.pop_expect(sm.addr_type())?;
                self.pop_expect(dm.addr_type())?;
            }
            11 => {
                // memory.fill memidx
                let midx = r.read_u32()? as usize;
                let m = *self
                    .module
                    .memories
                    .get(midx)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                if m.memory64 {
                    self.stats.mem64_ops_checked += 1;
                }
                let at = m.addr_type();
                self.pop_expect(at)?;
                self.pop_expect(ValType::I32)?;
                self.pop_expect(at)?;
            }
            12 => {
                // table.init elemidx tableidx
                let eidx = r.read_u32()? as usize;
                let tidx = r.read_u32()? as usize;
                let elem = self
                    .module
                    .elements
                    .get(eidx)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                let tbl = self
                    .module
                    .tables
                    .get(tidx)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                if !self
                    .canon
                    .is_ref_subtype(elem.elem_type, tbl.ty.elem_type, self.module)
                {
                    return Err(ValidationError::TypeMismatch);
                }
                let at = tbl.ty.addr_type();
                self.pop_expect(ValType::I32)?;
                self.pop_expect(ValType::I32)?;
                self.pop_expect(at)?;
            }
            13 => {
                // elem.drop
                let eidx = r.read_u32()? as usize;
                if eidx >= self.module.elements.len() {
                    return Err(ValidationError::IndexOutOfBounds);
                }
            }
            14 => {
                // table.copy dst src
                let dst = r.read_u32()? as usize;
                let src = r.read_u32()? as usize;
                let dt = self
                    .module
                    .tables
                    .get(dst)
                    .ok_or(ValidationError::IndexOutOfBounds)?
                    .ty;
                let st = self
                    .module
                    .tables
                    .get(src)
                    .ok_or(ValidationError::IndexOutOfBounds)?
                    .ty;
                if !self
                    .canon
                    .is_ref_subtype(st.elem_type, dt.elem_type, self.module)
                {
                    return Err(ValidationError::TypeMismatch);
                }
                let len_ty = if dt.table64 && st.table64 {
                    ValType::I64
                } else {
                    ValType::I32
                };
                self.pop_expect(len_ty)?;
                self.pop_expect(st.addr_type())?;
                self.pop_expect(dt.addr_type())?;
            }
            15 => {
                // table.grow
                let tidx = r.read_u32()? as usize;
                let tt = self
                    .module
                    .tables
                    .get(tidx)
                    .ok_or(ValidationError::IndexOutOfBounds)?
                    .ty;
                let at = tt.addr_type();
                self.pop_expect(at)?;
                self.pop_expect(ValType::Ref(tt.elem_type))?;
                self.push_op(at);
            }
            16 => {
                // table.size
                let tidx = r.read_u32()? as usize;
                let tt = self
                    .module
                    .tables
                    .get(tidx)
                    .ok_or(ValidationError::IndexOutOfBounds)?
                    .ty;
                self.push_op(tt.addr_type());
            }
            17 => {
                // table.fill
                let tidx = r.read_u32()? as usize;
                let tt = self
                    .module
                    .tables
                    .get(tidx)
                    .ok_or(ValidationError::IndexOutOfBounds)?
                    .ty;
                let at = tt.addr_type();
                self.pop_expect(at)?;
                self.pop_expect(ValType::Ref(tt.elem_type))?;
                self.pop_expect(at)?;
            }
            _ => return Err(ValidationError::InvalidOpcode),
        }
        Ok(())
    }

    fn step_simd_op(&mut self, r: &mut ByteReader<'_>) -> Result<(), ValidationError> {
        let sub = r.read_u32()?;
        match sub {
            // v128 loads
            0 => self.check_load(r, 16, ValType::V128)?,
            1..=6 | 10 | 93 => self.check_load(r, 8, ValType::V128)?,
            7 => self.check_load(r, 1, ValType::V128)?,
            8 => self.check_load(r, 2, ValType::V128)?,
            9 | 92 => self.check_load(r, 4, ValType::V128)?,
            // v128.store
            11 => self.check_store(r, 16, ValType::V128)?,
            // v128.const
            12 => {
                let _ = r.read_bytes(16)?;
                self.push_op(ValType::V128);
            }
            // i8x16.shuffle
            13 => {
                let lanes = r.read_bytes(16)?;
                if lanes.iter().any(|&l| l >= 32) {
                    return Err(ValidationError::InvalidOpcode);
                }
                self.pop_expect(ValType::V128)?;
                self.pop_expect(ValType::V128)?;
                self.push_op(ValType::V128);
            }
            // splats
            15 | 16 | 17 => {
                self.pop_expect(ValType::I32)?;
                self.push_op(ValType::V128);
            }
            18 => {
                self.pop_expect(ValType::I64)?;
                self.push_op(ValType::V128);
            }
            19 => {
                self.pop_expect(ValType::F32)?;
                self.push_op(ValType::V128);
            }
            20 => {
                self.pop_expect(ValType::F64)?;
                self.push_op(ValType::V128);
            }
            // extract_lane
            21 | 22 => {
                let lane = r.read_u8()?;
                if lane >= 16 {
                    return Err(ValidationError::InvalidOpcode);
                }
                self.pop_expect(ValType::V128)?;
                self.push_op(ValType::I32);
            }
            24 | 25 => {
                let lane = r.read_u8()?;
                if lane >= 8 {
                    return Err(ValidationError::InvalidOpcode);
                }
                self.pop_expect(ValType::V128)?;
                self.push_op(ValType::I32);
            }
            27 => {
                let lane = r.read_u8()?;
                if lane >= 4 {
                    return Err(ValidationError::InvalidOpcode);
                }
                self.pop_expect(ValType::V128)?;
                self.push_op(ValType::I32);
            }
            29 => {
                let lane = r.read_u8()?;
                if lane >= 2 {
                    return Err(ValidationError::InvalidOpcode);
                }
                self.pop_expect(ValType::V128)?;
                self.push_op(ValType::I64);
            }
            31 => {
                let lane = r.read_u8()?;
                if lane >= 4 {
                    return Err(ValidationError::InvalidOpcode);
                }
                self.pop_expect(ValType::V128)?;
                self.push_op(ValType::F32);
            }
            33 => {
                let lane = r.read_u8()?;
                if lane >= 2 {
                    return Err(ValidationError::InvalidOpcode);
                }
                self.pop_expect(ValType::V128)?;
                self.push_op(ValType::F64);
            }
            // replace_lane
            23 => {
                let lane = r.read_u8()?;
                if lane >= 16 {
                    return Err(ValidationError::InvalidOpcode);
                }
                self.pop_expect(ValType::I32)?;
                self.pop_expect(ValType::V128)?;
                self.push_op(ValType::V128);
            }
            26 => {
                let lane = r.read_u8()?;
                if lane >= 8 {
                    return Err(ValidationError::InvalidOpcode);
                }
                self.pop_expect(ValType::I32)?;
                self.pop_expect(ValType::V128)?;
                self.push_op(ValType::V128);
            }
            28 => {
                let lane = r.read_u8()?;
                if lane >= 4 {
                    return Err(ValidationError::InvalidOpcode);
                }
                self.pop_expect(ValType::I32)?;
                self.pop_expect(ValType::V128)?;
                self.push_op(ValType::V128);
            }
            30 => {
                let lane = r.read_u8()?;
                if lane >= 2 {
                    return Err(ValidationError::InvalidOpcode);
                }
                self.pop_expect(ValType::I64)?;
                self.pop_expect(ValType::V128)?;
                self.push_op(ValType::V128);
            }
            32 => {
                let lane = r.read_u8()?;
                if lane >= 4 {
                    return Err(ValidationError::InvalidOpcode);
                }
                self.pop_expect(ValType::F32)?;
                self.pop_expect(ValType::V128)?;
                self.push_op(ValType::V128);
            }
            34 => {
                let lane = r.read_u8()?;
                if lane >= 2 {
                    return Err(ValidationError::InvalidOpcode);
                }
                self.pop_expect(ValType::F64)?;
                self.pop_expect(ValType::V128)?;
                self.push_op(ValType::V128);
            }
            // v128.bitselect (ternary)
            82 => {
                self.pop_expect(ValType::V128)?;
                self.pop_expect(ValType::V128)?;
                self.pop_expect(ValType::V128)?;
                self.push_op(ValType::V128);
            }
            // v128 -> i32 (any_true, all_true, bitmask)
            83 | 99 | 100 | 131 | 132 | 163 | 164 | 195 | 196 => {
                self.pop_expect(ValType::V128)?;
                self.push_op(ValType::I32);
            }
            // shifts: (v128, i32) -> v128
            107 | 108 | 109 | 139 | 140 | 141 | 171 | 172 | 173 | 203 | 204 | 205 => {
                self.pop_expect(ValType::I32)?;
                self.pop_expect(ValType::V128)?;
                self.push_op(ValType::V128);
            }
            // unary v128 -> v128
            77 | 94..=98 | 103..=106 | 116 | 124 | 125 | 128 | 129 | 135..=138 | 160 | 161
            | 167 | 168 | 192 | 193 | 199 | 200 | 224 | 225 | 227 | 236 | 237 | 239
            | 248..=255 => {
                self.pop_expect(ValType::V128)?;
                self.push_op(ValType::V128);
            }
            // binary v128 -> v128 (standard SIMD128)
            14 | 35..=76 | 78..=81 | 101 | 102 | 110..=115 | 118..=123 | 130 | 133 | 134
            | 142..=159 | 169 | 170 | 174..=191 | 206 | 209 | 214..=223 | 228..=235
            | 240..=247 => {
                self.pop_expect(ValType::V128)?;
                self.pop_expect(ValType::V128)?;
                self.push_op(ValType::V128);
            }
            // =================================================================
            // Wasm 3.0 Relaxed-SIMD Opcodes (0xFD 0x100 ..= 0x113)
            // =================================================================
            // Binary relaxed-SIMD:
            //   0x100 i8x16.relaxed_swizzle
            //   0x10D f32x4.relaxed_min, 0x10E f32x4.relaxed_max
            //   0x10F f64x2.relaxed_min, 0x110 f64x2.relaxed_max
            //   0x111 i16x8.relaxed_q15mulr_s
            //   0x112 i16x8.relaxed_dot_i8x16_i7x16_s
            0x100 | 0x10D..=0x112 => {
                self.stats.relaxed_simd_ops_checked += 1;
                self.pop_expect(ValType::V128)?;
                self.pop_expect(ValType::V128)?;
                self.push_op(ValType::V128);
            }
            // Unary relaxed-SIMD:
            //   0x101 i32x4.relaxed_trunc_f32x4_s
            //   0x102 i32x4.relaxed_trunc_f32x4_u
            //   0x103 i32x4.relaxed_trunc_f64x2_s_zero
            //   0x104 i32x4.relaxed_trunc_f64x2_u_zero
            0x101..=0x104 => {
                self.stats.relaxed_simd_ops_checked += 1;
                self.pop_expect(ValType::V128)?;
                self.push_op(ValType::V128);
            }
            // Ternary relaxed-SIMD:
            //   0x105 f32x4.relaxed_madd, 0x106 f32x4.relaxed_nmadd
            //   0x107 f64x2.relaxed_madd, 0x108 f64x2.relaxed_nmadd
            //   0x109..=0x10C relaxed_laneselect
            //   0x113 i32x4.relaxed_dot_i8x16_i7x16_add_s
            0x105..=0x10C | 0x113 => {
                self.stats.relaxed_simd_ops_checked += 1;
                self.pop_expect(ValType::V128)?;
                self.pop_expect(ValType::V128)?;
                self.pop_expect(ValType::V128)?;
                self.push_op(ValType::V128);
            }
            _ => return Err(ValidationError::InvalidOpcode),
        }
        Ok(())
    }
}

fn validate_heap_type(module: &DecodedModule<'_>, ht: HeapType) -> Result<(), ValidationError> {
    if let HeapType::Concrete(idx) = ht {
        if (idx as usize) >= module.types.len() {
            return Err(ValidationError::IndexOutOfBounds);
        }
    }
    Ok(())
}

fn top_heap_type(module: &DecodedModule<'_>, ht: HeapType) -> Result<HeapType, ValidationError> {
    use AbstractHeapType::*;
    Ok(match ht {
        HeapType::Abstract(Func | NoFunc) => HeapType::Abstract(Func),
        HeapType::Abstract(Extern | NoExtern) => HeapType::Abstract(Extern),
        HeapType::Abstract(Exn | NoExn) => HeapType::Abstract(Exn),
        HeapType::Abstract(Any | Eq | I31 | Struct | Array | None) => HeapType::Abstract(Any),
        HeapType::Concrete(idx) => {
            let def = module
                .types
                .get(idx as usize)
                .ok_or(ValidationError::IndexOutOfBounds)?;
            match def.composite {
                CompositeType::Func(_) => HeapType::Abstract(Func),
                CompositeType::Struct(_) | CompositeType::Array(_) => HeapType::Abstract(Any),
            }
        }
    })
}

fn get_func_type<'a>(
    module: &'a DecodedModule<'_>,
    idx: u32,
) -> Result<&'a FuncType, ValidationError> {
    let def = module
        .types
        .get(idx as usize)
        .ok_or(ValidationError::IndexOutOfBounds)?;
    match &def.composite {
        CompositeType::Func(ft) => Ok(ft),
        _ => Err(ValidationError::TypeMismatch),
    }
}

fn get_struct_fields<'a>(
    module: &'a DecodedModule<'_>,
    idx: u32,
) -> Result<&'a [FieldType], ValidationError> {
    let def = module
        .types
        .get(idx as usize)
        .ok_or(ValidationError::IndexOutOfBounds)?;
    match &def.composite {
        CompositeType::Struct(fs) => Ok(fs),
        _ => Err(ValidationError::TypeMismatch),
    }
}

fn get_array_field(module: &DecodedModule<'_>, idx: u32) -> Result<FieldType, ValidationError> {
    let def = module
        .types
        .get(idx as usize)
        .ok_or(ValidationError::IndexOutOfBounds)?;
    match def.composite {
        CompositeType::Array(f) => Ok(f),
        _ => Err(ValidationError::TypeMismatch),
    }
}

fn validate_const_expr(
    module: &DecodedModule<'_>,
    canon: &TypeCanonTable,
    expr_bytes: &[u8],
    expected: ValType,
    visible_globals: usize,
    declared_funcs: &mut BTreeSet<u32>,
) -> Result<(), ValidationError> {
    let mut r = ByteReader::new(expr_bytes);
    let mut stack: Vec<ValType> = Vec::new();
    loop {
        let op = r.read_u8()?;
        match op {
            0x0B => break,
            0x23 => {
                // global.get (must be immutable & declared prior)
                let gidx = r.read_u32()? as usize;
                if gidx >= visible_globals {
                    return Err(ValidationError::InvalidConstExpr);
                }
                let g = &module.globals[gidx];
                if g.ty.mutable {
                    return Err(ValidationError::InvalidConstExpr);
                }
                stack.push(g.ty.val_type);
            }
            0x41 => {
                let _ = r.read_i32()?;
                stack.push(ValType::I32);
            }
            0x42 => {
                let _ = r.read_i64()?;
                stack.push(ValType::I64);
            }
            0x43 => {
                let _ = r.read_bytes(4)?;
                stack.push(ValType::F32);
            }
            0x44 => {
                let _ = r.read_bytes(8)?;
                stack.push(ValType::F64);
            }
            // Extended-const i32 arithmetic
            0x6A | 0x6B | 0x6C => {
                let b = stack.pop().ok_or(ValidationError::StackUnderflow)?;
                let a = stack.pop().ok_or(ValidationError::StackUnderflow)?;
                if a != ValType::I32 || b != ValType::I32 {
                    return Err(ValidationError::TypeMismatch);
                }
                stack.push(ValType::I32);
            }
            // Extended-const i64 arithmetic
            0x7C | 0x7D | 0x7E => {
                let b = stack.pop().ok_or(ValidationError::StackUnderflow)?;
                let a = stack.pop().ok_or(ValidationError::StackUnderflow)?;
                if a != ValType::I64 || b != ValType::I64 {
                    return Err(ValidationError::TypeMismatch);
                }
                stack.push(ValType::I64);
            }
            0xD0 => {
                let ht = r.read_heap_type()?;
                validate_heap_type(module, ht)?;
                stack.push(ValType::Ref(RefType::nullable(ht)));
            }
            0xD2 => {
                let fidx = r.read_u32()?;
                let tidx = *module
                    .func_type_indices
                    .get(fidx as usize)
                    .ok_or(ValidationError::IndexOutOfBounds)?;
                declared_funcs.insert(fidx);
                stack.push(ValType::Ref(RefType::non_null(HeapType::Concrete(tidx))));
            }
            0xFB => {
                let sub = r.read_u32()?;
                match sub {
                    0 => {
                        let tidx = r.read_u32()?;
                        let fields = get_struct_fields(module, tidx)?;
                        for f in fields.iter().rev() {
                            let v = stack.pop().ok_or(ValidationError::StackUnderflow)?;
                            if !canon.is_val_subtype(v, f.storage.unpack(), module) {
                                return Err(ValidationError::TypeMismatch);
                            }
                        }
                        stack.push(ValType::Ref(RefType::non_null(HeapType::Concrete(tidx))));
                    }
                    1 => {
                        let tidx = r.read_u32()?;
                        let fields = get_struct_fields(module, tidx)?;
                        if !fields.iter().all(|f| f.storage.is_defaultable()) {
                            return Err(ValidationError::TypeMismatch);
                        }
                        stack.push(ValType::Ref(RefType::non_null(HeapType::Concrete(tidx))));
                    }
                    6 => {
                        let tidx = r.read_u32()?;
                        let field = get_array_field(module, tidx)?;
                        let len = stack.pop().ok_or(ValidationError::StackUnderflow)?;
                        let init = stack.pop().ok_or(ValidationError::StackUnderflow)?;
                        if len != ValType::I32
                            || !canon.is_val_subtype(init, field.storage.unpack(), module)
                        {
                            return Err(ValidationError::TypeMismatch);
                        }
                        stack.push(ValType::Ref(RefType::non_null(HeapType::Concrete(tidx))));
                    }
                    7 => {
                        let tidx = r.read_u32()?;
                        let field = get_array_field(module, tidx)?;
                        if !field.storage.is_defaultable() {
                            return Err(ValidationError::TypeMismatch);
                        }
                        let len = stack.pop().ok_or(ValidationError::StackUnderflow)?;
                        if len != ValType::I32 {
                            return Err(ValidationError::TypeMismatch);
                        }
                        stack.push(ValType::Ref(RefType::non_null(HeapType::Concrete(tidx))));
                    }
                    8 => {
                        let tidx = r.read_u32()?;
                        let len = r.read_u32()?;
                        let field = get_array_field(module, tidx)?;
                        for _ in 0..len {
                            let v = stack.pop().ok_or(ValidationError::StackUnderflow)?;
                            if !canon.is_val_subtype(v, field.storage.unpack(), module) {
                                return Err(ValidationError::TypeMismatch);
                            }
                        }
                        stack.push(ValType::Ref(RefType::non_null(HeapType::Concrete(tidx))));
                    }
                    28 => {
                        let v = stack.pop().ok_or(ValidationError::StackUnderflow)?;
                        if v != ValType::I32 {
                            return Err(ValidationError::TypeMismatch);
                        }
                        stack.push(ValType::Ref(RefType::non_null(HeapType::Abstract(
                            AbstractHeapType::I31,
                        ))));
                    }
                    _ => return Err(ValidationError::InvalidConstExpr),
                }
            }
            0xFD => {
                let sub = r.read_u32()?;
                if sub == 12 {
                    let _ = r.read_bytes(16)?;
                    stack.push(ValType::V128);
                } else {
                    return Err(ValidationError::InvalidConstExpr);
                }
            }
            _ => return Err(ValidationError::InvalidConstExpr),
        }
    }
    if !r.is_eof() || stack.len() != 1 {
        return Err(ValidationError::InvalidConstExpr);
    }
    if !canon.is_val_subtype(stack[0], expected, module) {
        return Err(ValidationError::TypeMismatch);
    }
    Ok(())
}

/// Validate a decoded Wasm 3.0 module end-to-end and return detailed stats.
pub fn validate_module(module: &DecodedModule<'_>) -> Result<ValidationStats, ValidationError> {
    // 1. Canonicalize & subtype-check all `rec` groups
    let canon = TypeCanonTable::build(module)?;

    let mut stats = ValidationStats {
        types_checked: module.types.len() as u32,
        unique_rec_groups: canon.unique_rec_groups,
        dedup_rec_hits: canon.dedup_hits,
        canon_digest: canon.digest,
        ..ValidationStats::default()
    };

    // 2. Validate function type indices
    for &tidx in &module.func_type_indices {
        let _ = get_func_type(module, tidx)?;
    }

    // 3. Validate tags (must point to a func type with EMPTY results!)
    for tag in &module.tags {
        let ft = get_func_type(module, tag.func_type_idx)?;
        if !ft.results.is_empty() {
            return Err(ValidationError::InvalidTryTable);
        }
    }

    // 4. Collect declared functions from globals, elements, exports, start
    let mut declared_funcs: BTreeSet<u32> = BTreeSet::new();
    for exp in &module.exports {
        match exp.kind {
            0x00 => {
                if (exp.index as usize) >= module.func_type_indices.len() {
                    return Err(ValidationError::IndexOutOfBounds);
                }
                declared_funcs.insert(exp.index);
            }
            0x01 => {
                if (exp.index as usize) >= module.tables.len() {
                    return Err(ValidationError::IndexOutOfBounds);
                }
            }
            0x02 => {
                if (exp.index as usize) >= module.memories.len() {
                    return Err(ValidationError::IndexOutOfBounds);
                }
            }
            0x03 => {
                if (exp.index as usize) >= module.globals.len() {
                    return Err(ValidationError::IndexOutOfBounds);
                }
            }
            0x04 => {
                if (exp.index as usize) >= module.tags.len() {
                    return Err(ValidationError::IndexOutOfBounds);
                }
            }
            _ => return Err(ValidationError::InvalidTypeEncoding),
        }
    }
    if let Some(sf) = module.start_func {
        let tidx = *module
            .func_type_indices
            .get(sf as usize)
            .ok_or(ValidationError::IndexOutOfBounds)?;
        let ft = get_func_type(module, tidx)?;
        if !ft.params.is_empty() || !ft.results.is_empty() {
            return Err(ValidationError::TypeMismatch);
        }
        declared_funcs.insert(sf);
    }

    // 5. Validate table initializers (using imported globals only)
    for tbl in &module.tables {
        validate_heap_type(module, tbl.ty.elem_type.heap)?;
        if let Some(init) = tbl.init_bytes {
            validate_const_expr(
                module,
                &canon,
                init,
                ValType::Ref(tbl.ty.elem_type),
                module.imported_globals as usize,
                &mut declared_funcs,
            )?;
        }
    }

    // 6. Validate globals (each global may reference previously defined immutable globals)
    for (gidx, g) in module.globals.iter().enumerate() {
        if let ValType::Ref(rt) = g.ty.val_type {
            validate_heap_type(module, rt.heap)?;
        }
        if gidx >= (module.imported_globals as usize) {
            validate_const_expr(
                module,
                &canon,
                g.init_bytes,
                g.ty.val_type,
                gidx,
                &mut declared_funcs,
            )?;
        }
    }

    // 7. Validate element segments
    for elem in &module.elements {
        validate_heap_type(module, elem.elem_type.heap)?;
        if let Some(off) = elem.offset_bytes {
            let tbl = module
                .tables
                .get(elem.table_idx as usize)
                .ok_or(ValidationError::IndexOutOfBounds)?;
            if !canon.is_ref_subtype(elem.elem_type, tbl.ty.elem_type, module) {
                return Err(ValidationError::TypeMismatch);
            }
            validate_const_expr(
                module,
                &canon,
                off,
                tbl.ty.addr_type(),
                module.globals.len(),
                &mut declared_funcs,
            )?;
        }
        for &fidx in &elem.func_indices {
            if (fidx as usize) >= module.func_type_indices.len() {
                return Err(ValidationError::IndexOutOfBounds);
            }
            declared_funcs.insert(fidx);
        }
        for init in &elem.init_exprs {
            validate_const_expr(
                module,
                &canon,
                init,
                ValType::Ref(elem.elem_type),
                module.globals.len(),
                &mut declared_funcs,
            )?;
        }
    }

    // 8. Validate data segments (multi-memory + memory64 offset check!)
    for d in &module.datas {
        if !d.passive {
            let m = module
                .memories
                .get(d.memory_idx as usize)
                .ok_or(ValidationError::IndexOutOfBounds)?;
            if let Some(off) = d.offset_bytes {
                validate_const_expr(
                    module,
                    &canon,
                    off,
                    m.addr_type(),
                    module.globals.len(),
                    &mut declared_funcs,
                )?;
            }
        }
    }

    // 9. Validate every function body!
    for (body_i, body) in module.bodies.iter().enumerate() {
        let func_idx = (module.imported_funcs as usize) + body_i;
        let tidx = module.func_type_indices[func_idx];
        let ft = get_func_type(module, tidx)?;

        let mut locals = Vec::with_capacity(ft.params.len() + 16);
        let mut local_init = Vec::with_capacity(ft.params.len() + 16);
        for &p in &ft.params {
            locals.push(p);
            local_init.push(true);
        }
        for &(cnt, ty) in &body.locals {
            if let ValType::Ref(rt) = ty {
                validate_heap_type(module, rt.heap)?;
            }
            let init = ty.is_defaultable();
            for _ in 0..cnt {
                locals.push(ty);
                local_init.push(init);
            }
        }

        let mut fv = FuncValidator {
            module,
            canon: &canon,
            declared_funcs: &declared_funcs,
            locals,
            local_init,
            operands: Vec::with_capacity(32),
            ctrls: Vec::with_capacity(16),
            func_results: ft.results.clone(),
            stats: &mut stats,
        };
        fv.push_ctrl(FrameKind::Func, Vec::new(), ft.results.clone());
        fv.validate_body(body.expr_bytes)?;
        stats.funcs_checked += 1;
    }

    Ok(stats)
}
