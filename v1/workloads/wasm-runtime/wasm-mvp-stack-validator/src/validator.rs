use alloc::vec::Vec;
use smallvec::SmallVec;
use crate::types::{
    BlockKind, CtrlFrame, FuncType, GlobalMeta, ModuleCtx, OpdType, ValType, ValidationError,
    ValidationStats,
};

struct Cursor<'a> {
    data: &'a [u8],
    pos: usize,
}

impl<'a> Cursor<'a> {
    fn new(data: &'a [u8]) -> Self {
        Self { data, pos: 0 }
    }

    fn remaining(&self) -> usize {
        self.data.len() - self.pos
    }

    fn read_u8(&mut self) -> Result<u8, ValidationError> {
        if self.pos >= self.data.len() {
            return Err(ValidationError::MalformedBinary);
        }
        let b = self.data[self.pos];
        self.pos += 1;
        Ok(b)
    }

    fn read_bytes(&mut self, n: usize) -> Result<&'a [u8], ValidationError> {
        if self.remaining() < n {
            return Err(ValidationError::MalformedBinary);
        }
        let s = &self.data[self.pos..self.pos + n];
        self.pos += n;
        Ok(s)
    }

    fn read_u32_leb(&mut self) -> Result<u32, ValidationError> {
        let mut res: u32 = 0;
        let mut shift: u32 = 0;
        for i in 0..5 {
            let b = self.read_u8()?;
            if i == 4 && (b & 0xf0) != 0 {
                return Err(ValidationError::MalformedBinary);
            }
            res |= ((b & 0x7f) as u32) << shift;
            if (b & 0x80) == 0 {
                return Ok(res);
            }
            shift += 7;
        }
        Err(ValidationError::MalformedBinary)
    }

    fn read_s32_leb(&mut self) -> Result<i32, ValidationError> {
        let mut res: u32 = 0;
        let mut shift: u32 = 0;
        for i in 0..5 {
            let b = self.read_u8()?;
            if i == 4 {
                if (b & 0x80) != 0 {
                    return Err(ValidationError::MalformedBinary);
                }
                let sign_bit = b & 0x08;
                let hi = b & 0x70;
                if (sign_bit == 0 && hi != 0) || (sign_bit != 0 && hi != 0x70) {
                    return Err(ValidationError::MalformedBinary);
                }
            }
            res |= ((b & 0x7f) as u32) << shift;
            shift += 7;
            if (b & 0x80) == 0 {
                if shift < 32 && (b & 0x40) != 0 {
                    res |= !0u32 << shift;
                }
                return Ok(res as i32);
            }
        }
        Err(ValidationError::MalformedBinary)
    }

    fn read_s64_leb(&mut self) -> Result<i64, ValidationError> {
        let mut res: u64 = 0;
        let mut shift: u32 = 0;
        for i in 0..10 {
            let b = self.read_u8()?;
            if i == 9 {
                if (b & 0x80) != 0 || (b != 0x00 && b != 0x7f) {
                    return Err(ValidationError::MalformedBinary);
                }
            }
            res |= ((b & 0x7f) as u64) << shift;
            shift += 7;
            if (b & 0x80) == 0 {
                if shift < 64 && (b & 0x40) != 0 {
                    res |= !0u64 << shift;
                }
                return Ok(res as i64);
            }
        }
        Err(ValidationError::MalformedBinary)
    }
}

struct StackValidator<'a> {
    ctx: &'a ModuleCtx,
    locals: Vec<ValType>,
    return_types: SmallVec<[ValType; 1]>,
    opds: Vec<OpdType>,
    ctrls: Vec<CtrlFrame>,
    stats: &'a mut ValidationStats,
}

impl<'a> StackValidator<'a> {
    fn new(
        ctx: &'a ModuleCtx,
        func_ty: &FuncType,
        local_decls: &[ValType],
        stats: &'a mut ValidationStats,
    ) -> Self {
        let mut locals = Vec::with_capacity(func_ty.params.len() + local_decls.len());
        locals.extend_from_slice(&func_ty.params);
        locals.extend_from_slice(local_decls);

        let mut return_types = SmallVec::new();
        return_types.extend_from_slice(&func_ty.results);

        let mut end_types = SmallVec::new();
        end_types.extend_from_slice(&func_ty.results);

        let mut ctrls = Vec::with_capacity(16);
        ctrls.push(CtrlFrame {
            kind: BlockKind::Function,
            start_types: SmallVec::new(),
            end_types,
            height: 0,
            unreachable: false,
        });

        Self {
            ctx,
            locals,
            return_types,
            opds: Vec::with_capacity(32),
            ctrls,
            stats,
        }
    }

    #[inline]
    fn push_opd(&mut self, t: OpdType) {
        self.opds.push(t);
        if self.opds.len() as u32 > self.stats.max_opd_depth {
            self.stats.max_opd_depth = self.opds.len() as u32;
        }
    }

    #[inline]
    fn push_known(&mut self, t: ValType) {
        self.push_opd(OpdType::Known(t));
    }

    #[inline]
    fn pop_opd(&mut self) -> Result<OpdType, ValidationError> {
        let ctrl = self.ctrls.last().ok_or(ValidationError::StackUnderflow)?;
        if self.opds.len() == ctrl.height {
            if ctrl.unreachable {
                self.stats.polymorphic_pops += 1;
                return Ok(OpdType::Unknown);
            }
            return Err(ValidationError::StackUnderflow);
        }
        Ok(self.opds.pop().unwrap())
    }

    #[inline]
    fn pop_opd_expect(&mut self, expect: OpdType) -> Result<OpdType, ValidationError> {
        let actual = self.pop_opd()?;
        match (actual, expect) {
            (OpdType::Unknown, _) => Ok(expect),
            (_, OpdType::Unknown) => Ok(actual),
            (OpdType::Known(a), OpdType::Known(b)) if a == b => Ok(actual),
            _ => Err(ValidationError::TypeMismatch),
        }
    }

    #[inline]
    fn pop_known(&mut self, expect: ValType) -> Result<(), ValidationError> {
        self.pop_opd_expect(OpdType::Known(expect))?;
        Ok(())
    }

    fn pop_opds(&mut self, expected: &[ValType]) -> Result<(), ValidationError> {
        for &t in expected.iter().rev() {
            self.pop_known(t)?;
        }
        Ok(())
    }

    fn push_opds(&mut self, types: &[ValType]) {
        for &t in types {
            self.push_known(t);
        }
    }

    fn push_ctrl(
        &mut self,
        kind: BlockKind,
        start_types: SmallVec<[ValType; 2]>,
        end_types: SmallVec<[ValType; 2]>,
    ) {
        let height = self.opds.len();
        self.ctrls.push(CtrlFrame {
            kind,
            start_types: start_types.clone(),
            end_types,
            height,
            unreachable: false,
        });
        if self.ctrls.len() as u32 > self.stats.max_ctrl_depth {
            self.stats.max_ctrl_depth = self.ctrls.len() as u32;
        }
        self.push_opds(&start_types);
    }

    fn pop_ctrl(&mut self) -> Result<CtrlFrame, ValidationError> {
        let frame = self.ctrls.last().cloned().ok_or(ValidationError::StackUnderflow)?;
        self.pop_opds(&frame.end_types)?;
        if self.opds.len() != frame.height {
            return Err(ValidationError::TrailingOperands);
        }
        self.ctrls.pop();
        Ok(frame)
    }

    fn unreachable_ctrl(&mut self) -> Result<(), ValidationError> {
        let ctrl = self.ctrls.last_mut().ok_or(ValidationError::StackUnderflow)?;
        self.opds.truncate(ctrl.height);
        ctrl.unreachable = true;
        Ok(())
    }

    fn get_label_types(&self, depth: u32) -> Result<SmallVec<[ValType; 2]>, ValidationError> {
        let idx = self
            .ctrls
            .len()
            .checked_sub(1 + depth as usize)
            .ok_or(ValidationError::UnknownLabel)?;
        let f = &self.ctrls[idx];
        Ok(if f.kind == BlockKind::Loop {
            f.start_types.clone()
        } else {
            f.end_types.clone()
        })
    }

    fn check_memarg(&self, align: u32, natural_log2: u32) -> Result<(), ValidationError> {
        if !self.ctx.has_memory {
            return Err(ValidationError::MissingMemory);
        }
        if align > natural_log2 {
            return Err(ValidationError::InvalidAlignment);
        }
        Ok(())
    }

    fn binop(&mut self, lhs: ValType, rhs: ValType, res: ValType) -> Result<(), ValidationError> {
        self.pop_known(rhs)?;
        self.pop_known(lhs)?;
        self.push_known(res);
        Ok(())
    }

    fn unop(&mut self, arg: ValType, res: ValType) -> Result<(), ValidationError> {
        self.pop_known(arg)?;
        self.push_known(res);
        Ok(())
    }

    fn validate_body(&mut self, c: &mut Cursor<'_>) -> Result<(), ValidationError> {
        while !self.ctrls.is_empty() {
            let op = c.read_u8()?;
            self.stats.checked_ops += 1;

            match op {
                0x00 => {
                    // unreachable
                    self.unreachable_ctrl()?;
                }
                0x01 => {
                    // nop
                }
                0x02 | 0x03 | 0x04 => {
                    // block, loop, if
                    let bt = c.read_u8()?;
                    let mut end_types = SmallVec::<[ValType; 2]>::new();
                    if bt != 0x40 {
                        let vt = ValType::from_byte(bt).ok_or(ValidationError::MalformedBinary)?;
                        end_types.push(vt);
                    }
                    if op == 0x04 {
                        self.pop_known(ValType::I32)?;
                    }
                    let kind = match op {
                        0x02 => BlockKind::Block,
                        0x03 => BlockKind::Loop,
                        _ => BlockKind::If,
                    };
                    self.push_ctrl(kind, SmallVec::new(), end_types);
                }
                0x05 => {
                    // else
                    let frame = self.pop_ctrl()?;
                    if frame.kind != BlockKind::If {
                        return Err(ValidationError::InvalidIfElse);
                    }
                    self.push_ctrl(BlockKind::Else, frame.start_types, frame.end_types);
                }
                0x0b => {
                    // end
                    let frame = self.pop_ctrl()?;
                    if frame.kind == BlockKind::If && frame.start_types != frame.end_types {
                        return Err(ValidationError::InvalidIfElse);
                    }
                    self.push_opds(&frame.end_types);
                }
                0x0c => {
                    // br
                    let depth = c.read_u32_leb()?;
                    self.stats.branch_checks += 1;
                    let lbl = self.get_label_types(depth)?;
                    self.pop_opds(&lbl)?;
                    self.unreachable_ctrl()?;
                }
                0x0d => {
                    // br_if
                    let depth = c.read_u32_leb()?;
                    self.stats.branch_checks += 1;
                    self.pop_known(ValType::I32)?;
                    let lbl = self.get_label_types(depth)?;
                    self.pop_opds(&lbl)?;
                    self.push_opds(&lbl);
                }
                0x0e => {
                    // br_table
                    let count = c.read_u32_leb()?;
                    if count > 4096 {
                        return Err(ValidationError::MalformedBinary);
                    }
                    let mut targets = Vec::with_capacity(count as usize + 1);
                    for _ in 0..=count {
                        targets.push(c.read_u32_leb()?);
                    }
                    self.stats.branch_checks += 1;
                    self.pop_known(ValType::I32)?;
                    let default_lbl = self.get_label_types(*targets.last().unwrap())?;
                    for &d in &targets {
                        let lbl = self.get_label_types(d)?;
                        if lbl.len() != default_lbl.len() {
                            return Err(ValidationError::BranchArityMismatch);
                        }
                        self.pop_opds(&lbl)?;
                        self.push_opds(&lbl);
                    }
                    self.pop_opds(&default_lbl)?;
                    self.unreachable_ctrl()?;
                }
                0x0f => {
                    // return
                    let ret = self.return_types.clone();
                    self.pop_opds(&ret)?;
                    self.unreachable_ctrl()?;
                }
                0x10 => {
                    // call
                    let fidx = c.read_u32_leb()?;
                    let tidx = *self
                        .ctx
                        .funcs
                        .get(fidx as usize)
                        .ok_or(ValidationError::UnknownFunc)?;
                    let fty = self
                        .ctx
                        .types
                        .get(tidx as usize)
                        .ok_or(ValidationError::UnknownType)?;
                    self.pop_opds(&fty.params)?;
                    self.push_opds(&fty.results);
                }
                0x11 => {
                    // call_indirect
                    if !self.ctx.has_table {
                        return Err(ValidationError::MissingTable);
                    }
                    let tidx = c.read_u32_leb()?;
                    let tbl = c.read_u8()?;
                    if tbl != 0x00 {
                        return Err(ValidationError::MalformedBinary);
                    }
                    let fty = self
                        .ctx
                        .types
                        .get(tidx as usize)
                        .ok_or(ValidationError::UnknownType)?;
                    self.pop_known(ValType::I32)?;
                    self.pop_opds(&fty.params)?;
                    self.push_opds(&fty.results);
                }
                0x1a => {
                    // drop
                    self.pop_opd()?;
                }
                0x1b => {
                    // select (polymorphic!)
                    self.pop_known(ValType::I32)?;
                    let t1 = self.pop_opd()?;
                    let t2 = self.pop_opd_expect(t1)?;
                    self.push_opd(t2);
                }
                0x20 => {
                    // local.get
                    let idx = c.read_u32_leb()?;
                    let vt = *self
                        .locals
                        .get(idx as usize)
                        .ok_or(ValidationError::UnknownLocal)?;
                    self.push_known(vt);
                }
                0x21 => {
                    // local.set
                    let idx = c.read_u32_leb()?;
                    let vt = *self
                        .locals
                        .get(idx as usize)
                        .ok_or(ValidationError::UnknownLocal)?;
                    self.pop_known(vt)?;
                }
                0x22 => {
                    // local.tee
                    let idx = c.read_u32_leb()?;
                    let vt = *self
                        .locals
                        .get(idx as usize)
                        .ok_or(ValidationError::UnknownLocal)?;
                    self.pop_known(vt)?;
                    self.push_known(vt);
                }
                0x23 => {
                    // global.get
                    let idx = c.read_u32_leb()?;
                    let gm = self
                        .ctx
                        .globals
                        .get(idx as usize)
                        .ok_or(ValidationError::UnknownGlobal)?;
                    self.push_known(gm.val_type);
                }
                0x24 => {
                    // global.set
                    let idx = c.read_u32_leb()?;
                    let gm = self
                        .ctx
                        .globals
                        .get(idx as usize)
                        .ok_or(ValidationError::UnknownGlobal)?;
                    if !gm.mutable {
                        return Err(ValidationError::ImmutableGlobal);
                    }
                    self.pop_known(gm.val_type)?;
                }
                // Loads: 0x28..0x35
                0x28 | 0x2c | 0x2d | 0x2e | 0x2f => {
                    let nat = if op == 0x28 { 2 } else if op <= 0x2d { 0 } else { 1 };
                    let align = c.read_u32_leb()?;
                    let _off = c.read_u32_leb()?;
                    self.check_memarg(align, nat)?;
                    self.unop(ValType::I32, ValType::I32)?;
                }
                0x29 | 0x30 | 0x31 | 0x32 | 0x33 | 0x34 | 0x35 => {
                    let nat = match op {
                        0x29 => 3,
                        0x30 | 0x31 => 0,
                        0x32 | 0x33 => 1,
                        _ => 2,
                    };
                    let align = c.read_u32_leb()?;
                    let _off = c.read_u32_leb()?;
                    self.check_memarg(align, nat)?;
                    self.unop(ValType::I32, ValType::I64)?;
                }
                0x2a => {
                    let align = c.read_u32_leb()?;
                    let _off = c.read_u32_leb()?;
                    self.check_memarg(align, 2)?;
                    self.unop(ValType::I32, ValType::F32)?;
                }
                0x2b => {
                    let align = c.read_u32_leb()?;
                    let _off = c.read_u32_leb()?;
                    self.check_memarg(align, 3)?;
                    self.unop(ValType::I32, ValType::F64)?;
                }
                // Stores: 0x36..0x3e
                0x36 | 0x3a | 0x3b => {
                    let nat = if op == 0x36 { 2 } else if op == 0x3a { 0 } else { 1 };
                    let align = c.read_u32_leb()?;
                    let _off = c.read_u32_leb()?;
                    self.check_memarg(align, nat)?;
                    self.pop_known(ValType::I32)?;
                    self.pop_known(ValType::I32)?;
                }
                0x37 | 0x3c | 0x3d | 0x3e => {
                    let nat = match op {
                        0x37 => 3,
                        0x3c => 0,
                        0x3d => 1,
                        _ => 2,
                    };
                    let align = c.read_u32_leb()?;
                    let _off = c.read_u32_leb()?;
                    self.check_memarg(align, nat)?;
                    self.pop_known(ValType::I64)?;
                    self.pop_known(ValType::I32)?;
                }
                0x38 => {
                    let align = c.read_u32_leb()?;
                    let _off = c.read_u32_leb()?;
                    self.check_memarg(align, 2)?;
                    self.pop_known(ValType::F32)?;
                    self.pop_known(ValType::I32)?;
                }
                0x39 => {
                    let align = c.read_u32_leb()?;
                    let _off = c.read_u32_leb()?;
                    self.check_memarg(align, 3)?;
                    self.pop_known(ValType::F64)?;
                    self.pop_known(ValType::I32)?;
                }
                0x3f => {
                    if !self.ctx.has_memory {
                        return Err(ValidationError::MissingMemory);
                    }
                    if c.read_u8()? != 0x00 {
                        return Err(ValidationError::MalformedBinary);
                    }
                    self.push_known(ValType::I32);
                }
                0x40 => {
                    if !self.ctx.has_memory {
                        return Err(ValidationError::MissingMemory);
                    }
                    if c.read_u8()? != 0x00 {
                        return Err(ValidationError::MalformedBinary);
                    }
                    self.unop(ValType::I32, ValType::I32)?;
                }
                0x41 => {
                    let _ = c.read_s32_leb()?;
                    self.push_known(ValType::I32);
                }
                0x42 => {
                    let _ = c.read_s64_leb()?;
                    self.push_known(ValType::I64);
                }
                0x43 => {
                    c.read_bytes(4)?;
                    self.push_known(ValType::F32);
                }
                0x44 => {
                    c.read_bytes(8)?;
                    self.push_known(ValType::F64);
                }
                0x45 => self.unop(ValType::I32, ValType::I32)?,
                0x46..=0x4f => self.binop(ValType::I32, ValType::I32, ValType::I32)?,
                0x50 => self.unop(ValType::I64, ValType::I32)?,
                0x51..=0x5a => self.binop(ValType::I64, ValType::I64, ValType::I32)?,
                0x5b..=0x60 => self.binop(ValType::F32, ValType::F32, ValType::I32)?,
                0x61..=0x66 => self.binop(ValType::F64, ValType::F64, ValType::I32)?,
                0x67..=0x69 => self.unop(ValType::I32, ValType::I32)?,
                0x6a..=0x78 => self.binop(ValType::I32, ValType::I32, ValType::I32)?,
                0x79..=0x7b => self.unop(ValType::I64, ValType::I64)?,
                0x7c..=0x8a => self.binop(ValType::I64, ValType::I64, ValType::I64)?,
                0x8b..=0x91 => self.unop(ValType::F32, ValType::F32)?,
                0x92..=0x98 => self.binop(ValType::F32, ValType::F32, ValType::F32)?,
                0x99..=0x9f => self.unop(ValType::F64, ValType::F64)?,
                0xa0..=0xa6 => self.binop(ValType::F64, ValType::F64, ValType::F64)?,
                0xa7 => self.unop(ValType::I64, ValType::I32)?,
                0xa8 | 0xa9 => self.unop(ValType::F32, ValType::I32)?,
                0xaa | 0xab => self.unop(ValType::F64, ValType::I32)?,
                0xac | 0xad => self.unop(ValType::I32, ValType::I64)?,
                0xae | 0xaf => self.unop(ValType::F32, ValType::I64)?,
                0xb0 | 0xb1 => self.unop(ValType::F64, ValType::I64)?,
                0xb2 | 0xb3 => self.unop(ValType::I32, ValType::F32)?,
                0xb4 | 0xb5 => self.unop(ValType::I64, ValType::F32)?,
                0xb6 => self.unop(ValType::F64, ValType::F32)?,
                0xb7 | 0xb8 => self.unop(ValType::I32, ValType::F64)?,
                0xb9 | 0xba => self.unop(ValType::I64, ValType::F64)?,
                0xbb => self.unop(ValType::F32, ValType::F64)?,
                0xbc => self.unop(ValType::F32, ValType::I32)?,
                0xbd => self.unop(ValType::F64, ValType::I64)?,
                0xbe => self.unop(ValType::I32, ValType::F32)?,
                0xbf => self.unop(ValType::I64, ValType::F64)?,
                _ => return Err(ValidationError::UnsupportedOpcode),
            }
        }
        if c.remaining() != 0 {
            return Err(ValidationError::MalformedBinary);
        }
        Ok(())
    }
}

pub fn validate_wasm_mvp(bytes: &[u8]) -> Result<ValidationStats, ValidationError> {
    let mut c = Cursor::new(bytes);
    let magic = c.read_bytes(4)?;
    let ver = c.read_bytes(4)?;
    if magic != [0x00, 0x61, 0x73, 0x6d] || ver != [0x01, 0x00, 0x00, 0x00] {
        return Err(ValidationError::MalformedBinary);
    }

    let mut ctx = ModuleCtx::default();
    let mut stats = ValidationStats::default();
    let mut last_id: u8 = 0;
    let mut import_funcs: usize = 0;
    let mut local_funcs: usize = 0;
    let mut code_bodies: usize = 0;

    while c.remaining() > 0 {
        let sec_id = c.read_u8()?;
        let sec_len = c.read_u32_leb()? as usize;
        let payload = c.read_bytes(sec_len)?;
        if sec_id != 0 {
            if sec_id <= last_id || sec_id > 11 {
                return Err(ValidationError::InvalidSectionOrder);
            }
            last_id = sec_id;
        }

        let mut sc = Cursor::new(payload);
        match sec_id {
            0 => {
                let nlen = sc.read_u32_leb()? as usize;
                sc.read_bytes(nlen)?;
            }
            1 => {
                let n = sc.read_u32_leb()?;
                for _ in 0..n {
                    if sc.read_u8()? != 0x60 {
                        return Err(ValidationError::MalformedBinary);
                    }
                    let np = sc.read_u32_leb()?;
                    let mut params = SmallVec::new();
                    for _ in 0..np {
                        let vt = ValType::from_byte(sc.read_u8()?)
                            .ok_or(ValidationError::MalformedBinary)?;
                        params.push(vt);
                    }
                    let nr = sc.read_u32_leb()?;
                    if nr > 1 {
                        return Err(ValidationError::MalformedBinary);
                    }
                    let mut results = SmallVec::new();
                    for _ in 0..nr {
                        let vt = ValType::from_byte(sc.read_u8()?)
                            .ok_or(ValidationError::MalformedBinary)?;
                        results.push(vt);
                    }
                    ctx.types.push(FuncType { params, results });
                }
            }
            2 => {
                let n = sc.read_u32_leb()?;
                for _ in 0..n {
                    let mlen = sc.read_u32_leb()? as usize;
                    sc.read_bytes(mlen)?;
                    let flen = sc.read_u32_leb()? as usize;
                    sc.read_bytes(flen)?;
                    let kind = sc.read_u8()?;
                    match kind {
                        0x00 => {
                            let tidx = sc.read_u32_leb()?;
                            if (tidx as usize) >= ctx.types.len() {
                                return Err(ValidationError::UnknownType);
                            }
                            ctx.funcs.push(tidx);
                            import_funcs += 1;
                        }
                        0x01 => {
                            if sc.read_u8()? != 0x70 {
                                return Err(ValidationError::MalformedBinary);
                            }
                            let flag = sc.read_u8()?;
                            let _ = sc.read_u32_leb()?;
                            if flag == 1 {
                                let _ = sc.read_u32_leb()?;
                            }
                            ctx.has_table = true;
                        }
                        0x02 => {
                            let flag = sc.read_u8()?;
                            let _ = sc.read_u32_leb()?;
                            if flag == 1 {
                                let _ = sc.read_u32_leb()?;
                            }
                            ctx.has_memory = true;
                        }
                        0x03 => {
                            let vt = ValType::from_byte(sc.read_u8()?)
                                .ok_or(ValidationError::MalformedBinary)?;
                            let mutab = sc.read_u8()?;
                            if mutab > 1 {
                                return Err(ValidationError::MalformedBinary);
                            }
                            ctx.globals.push(GlobalMeta {
                                val_type: vt,
                                mutable: mutab == 1,
                            });
                        }
                        _ => return Err(ValidationError::MalformedBinary),
                    }
                }
            }
            3 => {
                let n = sc.read_u32_leb()?;
                for _ in 0..n {
                    let tidx = sc.read_u32_leb()?;
                    if (tidx as usize) >= ctx.types.len() {
                        return Err(ValidationError::UnknownType);
                    }
                    ctx.funcs.push(tidx);
                    local_funcs += 1;
                }
            }
            4 => {
                let n = sc.read_u32_leb()?;
                if n > 1 || (ctx.has_table && n > 0) {
                    return Err(ValidationError::MalformedBinary);
                }
                for _ in 0..n {
                    if sc.read_u8()? != 0x70 {
                        return Err(ValidationError::MalformedBinary);
                    }
                    let flag = sc.read_u8()?;
                    let minv = sc.read_u32_leb()?;
                    if flag == 1 {
                        let maxv = sc.read_u32_leb()?;
                        if maxv < minv {
                            return Err(ValidationError::MalformedBinary);
                        }
                    } else if flag != 0 {
                        return Err(ValidationError::MalformedBinary);
                    }
                    ctx.has_table = true;
                }
            }
            5 => {
                let n = sc.read_u32_leb()?;
                if n > 1 || (ctx.has_memory && n > 0) {
                    return Err(ValidationError::MalformedBinary);
                }
                for _ in 0..n {
                    let flag = sc.read_u8()?;
                    let minv = sc.read_u32_leb()?;
                    if minv > 65536 {
                        return Err(ValidationError::MalformedBinary);
                    }
                    if flag == 1 {
                        let maxv = sc.read_u32_leb()?;
                        if maxv > 65536 || maxv < minv {
                            return Err(ValidationError::MalformedBinary);
                        }
                    } else if flag != 0 {
                        return Err(ValidationError::MalformedBinary);
                    }
                    ctx.has_memory = true;
                }
            }
            6 => {
                let n = sc.read_u32_leb()?;
                for _ in 0..n {
                    let vt = ValType::from_byte(sc.read_u8()?)
                        .ok_or(ValidationError::MalformedBinary)?;
                    let mutab = sc.read_u8()?;
                    if mutab > 1 {
                        return Err(ValidationError::MalformedBinary);
                    }
                    ctx.globals.push(GlobalMeta {
                        val_type: vt,
                        mutable: mutab == 1,
                    });
                    // skip init expr
                    loop {
                        let op = sc.read_u8()?;
                        match op {
                            0x0b => break,
                            0x41 => {
                                let _ = sc.read_s32_leb()?;
                            }
                            0x42 => {
                                let _ = sc.read_s64_leb()?;
                            }
                            0x43 => {
                                sc.read_bytes(4)?;
                            }
                            0x44 => {
                                sc.read_bytes(8)?;
                            }
                            0x23 => {
                                let _ = sc.read_u32_leb()?;
                            }
                            _ => return Err(ValidationError::MalformedBinary),
                        }
                    }
                }
            }
            7 => {
                let n = sc.read_u32_leb()?;
                for _ in 0..n {
                    let nlen = sc.read_u32_leb()? as usize;
                    sc.read_bytes(nlen)?;
                    let kind = sc.read_u8()?;
                    let idx = sc.read_u32_leb()?;
                    match kind {
                        0x00 => {
                            if (idx as usize) >= ctx.funcs.len() {
                                return Err(ValidationError::UnknownFunc);
                            }
                        }
                        0x01 => {
                            if !ctx.has_table || idx != 0 {
                                return Err(ValidationError::MissingTable);
                            }
                        }
                        0x02 => {
                            if !ctx.has_memory || idx != 0 {
                                return Err(ValidationError::MissingMemory);
                            }
                        }
                        0x03 => {
                            if (idx as usize) >= ctx.globals.len() {
                                return Err(ValidationError::UnknownGlobal);
                            }
                        }
                        _ => return Err(ValidationError::MalformedBinary),
                    }
                }
            }
            8 => {
                let fidx = sc.read_u32_leb()?;
                if (fidx as usize) >= ctx.funcs.len() {
                    return Err(ValidationError::UnknownFunc);
                }
            }
            10 => {
                let n = sc.read_u32_leb()?;
                if n as usize != local_funcs {
                    return Err(ValidationError::MalformedBinary);
                }
                code_bodies = n as usize;
                for i in 0..n as usize {
                    let body_len = sc.read_u32_leb()? as usize;
                    let body = sc.read_bytes(body_len)?;
                    let mut bc = Cursor::new(body);
                    let lg = bc.read_u32_leb()?;
                    let mut local_decls = Vec::new();
                    for _ in 0..lg {
                        let cnt = bc.read_u32_leb()?;
                        let vt = ValType::from_byte(bc.read_u8()?)
                            .ok_or(ValidationError::MalformedBinary)?;
                        for _ in 0..cnt {
                            local_decls.push(vt);
                        }
                    }
                    let fidx = import_funcs + i;
                    let tidx = ctx.funcs[fidx];
                    let fty = &ctx.types[tidx as usize];
                    let mut sv = StackValidator::new(&ctx, fty, &local_decls, &mut stats);
                    sv.validate_body(&mut bc)?;
                    stats.checked_funcs += 1;
                }
            }
            _ => {
                // Element / Data skipped
                sc.pos = sc.data.len();
            }
        }
        if sc.remaining() != 0 && sec_id != 0 {
            return Err(ValidationError::MalformedBinary);
        }
    }

    if code_bodies != local_funcs {
        return Err(ValidationError::MalformedBinary);
    }
    Ok(stats)
}

pub fn validate_with_wasmparser(bytes: &[u8]) -> bool {
    let mut validator = wasmparser::Validator::new_with_features(wasmparser::WasmFeatures::WASM1);
    validator.validate_all(bytes).is_ok()
}
