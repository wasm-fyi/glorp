use alloc::vec;
use alloc::vec::Vec;
use crate::dex_format::{CodeItem, DexFile, NO_INDEX};

pub enum HeapObj {
    Instance { class_idx: u32, fields: Vec<u32> },
    Array { elem_type: u32, data: Vec<u32> },
    Str { string_idx: u32 },
}

pub struct Frame {
    pub method_idx: u32,
    pub class_def_idx: usize,
    pub is_virtual: bool,
    pub encoded_idx: usize,
    pub regs: Vec<u32>,
    pub pc: usize,
}

pub struct DalvikVm {
    pub heap: Vec<HeapObj>,
    pub statics: Vec<u32>,
    pub frames: Vec<Frame>,
    pub result_lo: u32,
    pub result_hi: u32,
    pub pending_exception: u32,
    pub insn_count: u64,
    pub invoke_count: u64,
    pub throw_count: u64,
    pub catch_count: u64,
}

fn is_subtype(dex: &DexFile, sub_type: u32, sup_type: u32) -> bool {
    if sub_type == sup_type {
        return true;
    }
    let mut cur = sub_type;
    for _ in 0..16 {
        if let Some(&Some(cd_idx)) = dex.type_to_class.get(cur as usize) {
            let sup = dex.class_defs[cd_idx].superclass_idx;
            if sup == sup_type {
                return true;
            }
            if sup == NO_INDEX || sup == cur {
                return false;
            }
            cur = sup;
        } else {
            return false;
        }
    }
    false
}

impl DalvikVm {
    pub fn new(dex: &DexFile) -> Self {
        let mut num_statics = 0usize;
        for f in &dex.field_ids {
            let _ = f;
            num_statics += 1;
        }
        // Index 0 is null reference
        let mut heap = Vec::new();
        heap.push(HeapObj::Str { string_idx: 0 });
        Self {
            heap,
            statics: vec![0u32; num_statics.max(16)],
            frames: Vec::new(),
            result_lo: 0,
            result_hi: 0,
            pending_exception: 0,
            insn_count: 0,
            invoke_count: 0,
            throw_count: 0,
            catch_count: 0,
        }
    }

    fn get_code<'a>(&self, dex: &'a DexFile, f: &Frame) -> Result<&'a CodeItem, ()> {
        let cd = &dex.class_defs[f.class_def_idx];
        let em = if f.is_virtual {
            &cd.virtual_methods[f.encoded_idx]
        } else {
            &cd.direct_methods[f.encoded_idx]
        };
        em.code.as_ref().ok_or(())
    }

    fn push_frame(&mut self, dex: &DexFile, method_idx: u32, args: &[u32]) -> Result<(), ()> {
        let (cd_idx, is_virt, em_idx) = dex
            .method_map
            .get(method_idx as usize)
            .and_then(|x| *x)
            .ok_or(())?;
        let cd = &dex.class_defs[cd_idx];
        let em = if is_virt {
            &cd.virtual_methods[em_idx]
        } else {
            &cd.direct_methods[em_idx]
        };
        let code = em.code.as_ref().ok_or(())?;
        let reg_cnt = code.registers_size as usize;
        let ins = code.ins_size as usize;
        if args.len() != ins || ins > reg_cnt {
            return Err(());
        }
        let mut regs = vec![0u32; reg_cnt];
        let start = reg_cnt - ins;
        for (i, &v) in args.iter().enumerate() {
            regs[start + i] = v;
        }
        self.frames.push(Frame {
            method_idx,
            class_def_idx: cd_idx,
            is_virtual: is_virt,
            encoded_idx: em_idx,
            regs,
            pc: 0,
        });
        self.invoke_count += 1;
        Ok(())
    }

    fn resolve_virtual(&self, dex: &DexFile, obj_ref: u32, method_idx: u32) -> Result<u32, ()> {
        if obj_ref == 0 {
            return Err(());
        }
        let class_idx = match &self.heap[obj_ref as usize] {
            HeapObj::Instance { class_idx, .. } => *class_idx,
            _ => return Err(()),
        };
        let cd_idx = dex.type_to_class[class_idx as usize].ok_or(())?;
        let target_name = dex.method_ids[method_idx as usize].name_idx;
        for &vm_idx in &dex.class_defs[cd_idx].vtable {
            if dex.method_ids[vm_idx as usize].name_idx == target_name {
                return Ok(vm_idx);
            }
        }
        Err(())
    }

    fn resolve_super(&self, dex: &DexFile, caller_cd_idx: usize, method_idx: u32) -> Result<u32, ()> {
        let sup_type = dex.class_defs[caller_cd_idx].superclass_idx;
        if sup_type == NO_INDEX {
            return Err(());
        }
        let sup_cd_idx = dex.type_to_class[sup_type as usize].ok_or(())?;
        let target_name = dex.method_ids[method_idx as usize].name_idx;
        for &vm_idx in &dex.class_defs[sup_cd_idx].vtable {
            if dex.method_ids[vm_idx as usize].name_idx == target_name {
                return Ok(vm_idx);
            }
        }
        Err(())
    }

    fn throw_exception(&mut self, dex: &DexFile, ex_ref: u32) -> Result<(), ()> {
        self.throw_count += 1;
        let ex_type = match self.heap.get(ex_ref as usize) {
            Some(HeapObj::Instance { class_idx, .. }) => *class_idx,
            _ => return Err(()),
        };

        let mut is_caller = false;
        while let Some(top) = self.frames.last_mut() {
            let cur_pc = if is_caller {
                (top.pc as u32).saturating_sub(1)
            } else {
                top.pc as u32
            };
            is_caller = true;
            let cd = &dex.class_defs[top.class_def_idx];
            let em = if top.is_virtual {
                &cd.virtual_methods[top.encoded_idx]
            } else {
                &cd.direct_methods[top.encoded_idx]
            };
            let code = em.code.as_ref().ok_or(())?;
            let mut matched_addr: Option<u32> = None;
            for t in &code.tries {
                if cur_pc >= t.start_addr && cur_pc < t.start_addr + (t.insn_count as u32) {
                    let ch = &code.handlers[t.handler_idx];
                    for pair in &ch.handlers {
                        if is_subtype(dex, ex_type, pair.type_idx) {
                            matched_addr = Some(pair.addr);
                            break;
                        }
                    }
                    if matched_addr.is_none() {
                        matched_addr = ch.catch_all_addr;
                    }
                    if matched_addr.is_some() {
                        break;
                    }
                }
            }
            if let Some(addr) = matched_addr {
                top.pc = addr as usize;
                self.pending_exception = ex_ref;
                self.catch_count += 1;
                return Ok(());
            }
            self.frames.pop();
        }
        Err(())
    }

    pub fn run_method(
        &mut self,
        dex: &DexFile,
        method_idx: u32,
        args: &[u32],
        max_insns: u64,
    ) -> Result<u64, ()> {
        self.frames.clear();
        self.result_lo = 0;
        self.result_hi = 0;
        self.pending_exception = 0;
        self.push_frame(dex, method_idx, args)?;

        while !self.frames.is_empty() {
            if self.insn_count >= max_insns {
                return Err(());
            }
            self.insn_count += 1;

            let f_idx = self.frames.len() - 1;
            let pc = self.frames[f_idx].pc;
            let code_ptr: *const CodeItem = {
                let code = self.get_code(dex, &self.frames[f_idx])?;
                code as *const CodeItem
            };
            // SAFETY: `dex` is immutable for the duration of `run_method`.
            let code = unsafe { &*code_ptr };
            let insns = &code.insns;
            if pc >= insns.len() {
                return Err(());
            }
            let w0 = insns[pc];
            let op = (w0 & 0xFF) as u8;

            match op {
                // 0x00 nop
                0x00 => {
                    self.frames[f_idx].pc += 1;
                }
                // 0x01 move vA, vB
                0x01 | 0x07 => {
                    let va = ((w0 >> 8) & 0xF) as usize;
                    let vb = ((w0 >> 12) & 0xF) as usize;
                    let v = self.frames[f_idx].regs[vb];
                    self.frames[f_idx].regs[va] = v;
                    self.frames[f_idx].pc += 1;
                }
                // 0x02 move/from16 vAA, vBBBB
                0x02 | 0x08 => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let vbb = insns[pc + 1] as usize;
                    let v = self.frames[f_idx].regs[vbb];
                    self.frames[f_idx].regs[vaa] = v;
                    self.frames[f_idx].pc += 2;
                }
                // 0x04 move-wide vA, vB
                0x04 => {
                    let va = ((w0 >> 8) & 0xF) as usize;
                    let vb = ((w0 >> 12) & 0xF) as usize;
                    let lo = self.frames[f_idx].regs[vb];
                    let hi = self.frames[f_idx].regs[vb + 1];
                    self.frames[f_idx].regs[va] = lo;
                    self.frames[f_idx].regs[va + 1] = hi;
                    self.frames[f_idx].pc += 1;
                }
                // 0x0a move-result vAA / 0x0c move-result-object vAA
                0x0a | 0x0c => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    self.frames[f_idx].regs[vaa] = self.result_lo;
                    self.frames[f_idx].pc += 1;
                }
                // 0x0b move-result-wide vAA
                0x0b => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    self.frames[f_idx].regs[vaa] = self.result_lo;
                    self.frames[f_idx].regs[vaa + 1] = self.result_hi;
                    self.frames[f_idx].pc += 1;
                }
                // 0x0d move-exception vAA
                0x0d => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    self.frames[f_idx].regs[vaa] = self.pending_exception;
                    self.pending_exception = 0;
                    self.frames[f_idx].pc += 1;
                }
                // 0x0e return-void
                0x0e => {
                    self.frames.pop();
                }
                // 0x0f return vAA / 0x11 return-object vAA
                0x0f | 0x11 => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    self.result_lo = self.frames[f_idx].regs[vaa];
                    self.frames.pop();
                }
                // 0x10 return-wide vAA
                0x10 => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    self.result_lo = self.frames[f_idx].regs[vaa];
                    self.result_hi = self.frames[f_idx].regs[vaa + 1];
                    self.frames.pop();
                }
                // 0x12 const/4 vA, #+B
                0x12 => {
                    let va = ((w0 >> 8) & 0xF) as usize;
                    let raw = ((w0 >> 12) & 0xF) as i8;
                    let val = if (raw & 0x8) != 0 {
                        (raw | !0xF) as i32
                    } else {
                        raw as i32
                    };
                    self.frames[f_idx].regs[va] = val as u32;
                    self.frames[f_idx].pc += 1;
                }
                // 0x13 const/16 vAA, #+BBBB
                0x13 => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let val = (insns[pc + 1] as i16) as i32;
                    self.frames[f_idx].regs[vaa] = val as u32;
                    self.frames[f_idx].pc += 2;
                }
                // 0x14 const vAA, #+BBBBBBBB
                0x14 => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let val = (insns[pc + 1] as u32) | ((insns[pc + 2] as u32) << 16);
                    self.frames[f_idx].regs[vaa] = val;
                    self.frames[f_idx].pc += 3;
                }
                // 0x15 const/high16 vAA, #+BBBB0000
                0x15 => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let val = (insns[pc + 1] as u32) << 16;
                    self.frames[f_idx].regs[vaa] = val;
                    self.frames[f_idx].pc += 2;
                }
                // 0x16 const-wide/16 vAA, #+BBBB
                0x16 => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let val = (insns[pc + 1] as i16) as i64 as u64;
                    self.frames[f_idx].regs[vaa] = val as u32;
                    self.frames[f_idx].regs[vaa + 1] = (val >> 32) as u32;
                    self.frames[f_idx].pc += 2;
                }
                // 0x17 const-wide/32 vAA, #+BBBBBBBB
                0x17 => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let lo32 = ((insns[pc + 1] as u32) | ((insns[pc + 2] as u32) << 16)) as i32;
                    let val = lo32 as i64 as u64;
                    self.frames[f_idx].regs[vaa] = val as u32;
                    self.frames[f_idx].regs[vaa + 1] = (val >> 32) as u32;
                    self.frames[f_idx].pc += 3;
                }
                // 0x18 const-wide vAA, #+64bit
                0x18 => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let val = (insns[pc + 1] as u64)
                        | ((insns[pc + 2] as u64) << 16)
                        | ((insns[pc + 3] as u64) << 32)
                        | ((insns[pc + 4] as u64) << 48);
                    self.frames[f_idx].regs[vaa] = val as u32;
                    self.frames[f_idx].regs[vaa + 1] = (val >> 32) as u32;
                    self.frames[f_idx].pc += 5;
                }
                // 0x1a const-string vAA, string@BBBB
                0x1a => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let sid = insns[pc + 1] as u32;
                    let handle = self.heap.len() as u32;
                    self.heap.push(HeapObj::Str { string_idx: sid });
                    self.frames[f_idx].regs[vaa] = handle;
                    self.frames[f_idx].pc += 2;
                }
                // 0x20 instance-of vA, vB, type@CCCC
                0x20 => {
                    let va = ((w0 >> 8) & 0xF) as usize;
                    let vb = ((w0 >> 12) & 0xF) as usize;
                    let type_idx = insns[pc + 1] as u32;
                    let obj_ref = self.frames[f_idx].regs[vb];
                    let res = if obj_ref == 0 {
                        0u32
                    } else if let HeapObj::Instance { class_idx, .. } = self.heap[obj_ref as usize] {
                        if is_subtype(dex, class_idx, type_idx) { 1 } else { 0 }
                    } else {
                        0
                    };
                    self.frames[f_idx].regs[va] = res;
                    self.frames[f_idx].pc += 2;
                }
                // 0x21 array-length vA, vB
                0x21 => {
                    let va = ((w0 >> 8) & 0xF) as usize;
                    let vb = ((w0 >> 12) & 0xF) as usize;
                    let arr_ref = self.frames[f_idx].regs[vb];
                    let len = match self.heap.get(arr_ref as usize) {
                        Some(HeapObj::Array { data, .. }) => data.len() as u32,
                        _ => return Err(()),
                    };
                    self.frames[f_idx].regs[va] = len;
                    self.frames[f_idx].pc += 1;
                }
                // 0x22 new-instance vAA, type@BBBB
                0x22 => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let type_idx = insns[pc + 1] as u32;
                    let cd_idx = dex.type_to_class[type_idx as usize].ok_or(())?;
                    let n_fields = dex.class_defs[cd_idx].num_instance_fields as usize;
                    let handle = self.heap.len() as u32;
                    self.heap.push(HeapObj::Instance {
                        class_idx: type_idx,
                        fields: vec![0u32; n_fields.max(8)],
                    });
                    self.frames[f_idx].regs[vaa] = handle;
                    self.frames[f_idx].pc += 2;
                }
                // 0x23 new-array vA, vB, type@CCCC
                0x23 => {
                    let va = ((w0 >> 8) & 0xF) as usize;
                    let vb = ((w0 >> 12) & 0xF) as usize;
                    let type_idx = insns[pc + 1] as u32;
                    let len = self.frames[f_idx].regs[vb] as usize;
                    let handle = self.heap.len() as u32;
                    self.heap.push(HeapObj::Array {
                        elem_type: type_idx,
                        data: vec![0u32; len],
                    });
                    self.frames[f_idx].regs[va] = handle;
                    self.frames[f_idx].pc += 2;
                }
                // 0x24 filled-new-array {vC..vG}, type@BBBB
                0x24 => {
                    let count = ((w0 >> 12) & 0xF) as usize;
                    let g = ((w0 >> 8) & 0xF) as usize;
                    let type_idx = insns[pc + 1] as u32;
                    let w2 = insns[pc + 2];
                    let reg_idxs = [
                        (w2 & 0xF) as usize,
                        ((w2 >> 4) & 0xF) as usize,
                        ((w2 >> 8) & 0xF) as usize,
                        ((w2 >> 12) & 0xF) as usize,
                        g,
                    ];
                    let mut data = Vec::with_capacity(count);
                    for i in 0..count {
                        data.push(self.frames[f_idx].regs[reg_idxs[i]]);
                    }
                    let handle = self.heap.len() as u32;
                    self.heap.push(HeapObj::Array { elem_type: type_idx, data });
                    self.result_lo = handle;
                    self.frames[f_idx].pc += 3;
                }
                // 0x25 filled-new-array/range {vCCCC..vNNNN}, type@BBBB
                0x25 => {
                    let count = ((w0 >> 8) & 0xFF) as usize;
                    let type_idx = insns[pc + 1] as u32;
                    let first = insns[pc + 2] as usize;
                    let mut data = Vec::with_capacity(count);
                    for i in 0..count {
                        data.push(self.frames[f_idx].regs[first + i]);
                    }
                    let handle = self.heap.len() as u32;
                    self.heap.push(HeapObj::Array { elem_type: type_idx, data });
                    self.result_lo = handle;
                    self.frames[f_idx].pc += 3;
                }
                // 0x26 fill-array-data vAA, +BBBBBBBB
                0x26 => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let rel = ((insns[pc + 1] as u32) | ((insns[pc + 2] as u32) << 16)) as i32;
                    let pay = (pc as isize + rel as isize) as usize;
                    if insns[pay] != 0x0300 {
                        return Err(());
                    }
                    let elem_width = insns[pay + 1] as usize;
                    let size = ((insns[pay + 2] as u32) | ((insns[pay + 3] as u32) << 16)) as usize;
                    let arr_ref = self.frames[f_idx].regs[vaa];
                    if let Some(HeapObj::Array { data, .. }) = self.heap.get_mut(arr_ref as usize) {
                        if elem_width == 4 {
                            for i in 0..size.min(data.len()) {
                                let lo = insns[pay + 4 + i * 2] as u32;
                                let hi = insns[pay + 5 + i * 2] as u32;
                                data[i] = lo | (hi << 16);
                            }
                        } else if elem_width == 2 {
                            for i in 0..size.min(data.len()) {
                                data[i] = (insns[pay + 4 + i] as i16) as i32 as u32;
                            }
                        }
                    } else {
                        return Err(());
                    }
                    self.frames[f_idx].pc += 3;
                }
                // 0x27 throw vAA
                0x27 => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let ex_ref = self.frames[f_idx].regs[vaa];
                    self.throw_exception(dex, ex_ref)?;
                }
                // 0x28 goto +AA
                0x28 => {
                    let off = ((w0 >> 8) as u8) as i8 as isize;
                    self.frames[f_idx].pc = (pc as isize + off) as usize;
                }
                // 0x29 goto/16 +AAAA
                0x29 => {
                    let off = (insns[pc + 1] as i16) as isize;
                    self.frames[f_idx].pc = (pc as isize + off) as usize;
                }
                // 0x2b packed-switch vAA, +BBBBBBBB
                0x2b => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let key = self.frames[f_idx].regs[vaa] as i32;
                    let rel = ((insns[pc + 1] as u32) | ((insns[pc + 2] as u32) << 16)) as i32;
                    let pay = (pc as isize + rel as isize) as usize;
                    if insns[pay] != 0x0100 {
                        return Err(());
                    }
                    let size = insns[pay + 1] as i32;
                    let first_key = ((insns[pay + 2] as u32) | ((insns[pay + 3] as u32) << 16)) as i32;
                    let idx = key - first_key;
                    if idx >= 0 && idx < size {
                        let t_off = pay + 4 + (idx as usize) * 2;
                        let target_rel = ((insns[t_off] as u32) | ((insns[t_off + 1] as u32) << 16)) as i32;
                        self.frames[f_idx].pc = (pc as isize + target_rel as isize) as usize;
                    } else {
                        self.frames[f_idx].pc += 3;
                    }
                }
                // 0x2c sparse-switch vAA, +BBBBBBBB
                0x2c => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let key = self.frames[f_idx].regs[vaa] as i32;
                    let rel = ((insns[pc + 1] as u32) | ((insns[pc + 2] as u32) << 16)) as i32;
                    let pay = (pc as isize + rel as isize) as usize;
                    if insns[pay] != 0x0200 {
                        return Err(());
                    }
                    let size = insns[pay + 1] as usize;
                    let mut jumped = false;
                    // Binary search over sorted sparse-switch keys
                    let mut lo = 0usize;
                    let mut hi = size;
                    while lo < hi {
                        let mid = (lo + hi) / 2;
                        let k_off = pay + 2 + mid * 2;
                        let k = ((insns[k_off] as u32) | ((insns[k_off + 1] as u32) << 16)) as i32;
                        if k == key {
                            let t_off = pay + 2 + size * 2 + mid * 2;
                            let target_rel = ((insns[t_off] as u32) | ((insns[t_off + 1] as u32) << 16)) as i32;
                            self.frames[f_idx].pc = (pc as isize + target_rel as isize) as usize;
                            jumped = true;
                            break;
                        } else if k < key {
                            lo = mid + 1;
                        } else {
                            hi = mid;
                        }
                    }
                    if !jumped {
                        self.frames[f_idx].pc += 3;
                    }
                }
                // 0x31 cmp-long vAA, vBB, vCC
                0x31 => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let w1 = insns[pc + 1];
                    let vbb = (w1 & 0xFF) as usize;
                    let vcc = ((w1 >> 8) & 0xFF) as usize;
                    let a = self.read_wide(f_idx, vbb) as i64;
                    let b = self.read_wide(f_idx, vcc) as i64;
                    let cmp = if a < b { -1i32 } else if a > b { 1i32 } else { 0i32 };
                    self.frames[f_idx].regs[vaa] = cmp as u32;
                    self.frames[f_idx].pc += 2;
                }
                // 0x32..0x37 if-eq..if-le vA, vB, +CCCC
                0x32..=0x37 => {
                    let va = ((w0 >> 8) & 0xF) as usize;
                    let vb = ((w0 >> 12) & 0xF) as usize;
                    let a = self.frames[f_idx].regs[va] as i32;
                    let b = self.frames[f_idx].regs[vb] as i32;
                    let take = match op {
                        0x32 => a == b,
                        0x33 => a != b,
                        0x34 => a < b,
                        0x35 => a >= b,
                        0x36 => a > b,
                        0x37 => a <= b,
                        _ => false,
                    };
                    if take {
                        let off = (insns[pc + 1] as i16) as isize;
                        self.frames[f_idx].pc = (pc as isize + off) as usize;
                    } else {
                        self.frames[f_idx].pc += 2;
                    }
                }
                // 0x38..0x3d if-eqz..if-lez vAA, +BBBB
                0x38..=0x3d => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let a = self.frames[f_idx].regs[vaa] as i32;
                    let take = match op {
                        0x38 => a == 0,
                        0x39 => a != 0,
                        0x3a => a < 0,
                        0x3b => a >= 0,
                        0x3c => a > 0,
                        0x3d => a <= 0,
                        _ => false,
                    };
                    if take {
                        let off = (insns[pc + 1] as i16) as isize;
                        self.frames[f_idx].pc = (pc as isize + off) as usize;
                    } else {
                        self.frames[f_idx].pc += 2;
                    }
                }
                // 0x44 aget / 0x46 aget-object
                0x44 | 0x46 => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let w1 = insns[pc + 1];
                    let vbb = (w1 & 0xFF) as usize;
                    let vcc = ((w1 >> 8) & 0xFF) as usize;
                    let arr_ref = self.frames[f_idx].regs[vbb];
                    let idx = self.frames[f_idx].regs[vcc] as usize;
                    let val = match self.heap.get(arr_ref as usize) {
                        Some(HeapObj::Array { data, .. }) if idx < data.len() => data[idx],
                        _ => return Err(()),
                    };
                    self.frames[f_idx].regs[vaa] = val;
                    self.frames[f_idx].pc += 2;
                }
                // 0x4b aput / 0x4d aput-object
                0x4b | 0x4d => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let w1 = insns[pc + 1];
                    let vbb = (w1 & 0xFF) as usize;
                    let vcc = ((w1 >> 8) & 0xFF) as usize;
                    let val = self.frames[f_idx].regs[vaa];
                    let arr_ref = self.frames[f_idx].regs[vbb];
                    let idx = self.frames[f_idx].regs[vcc] as usize;
                    match self.heap.get_mut(arr_ref as usize) {
                        Some(HeapObj::Array { data, .. }) if idx < data.len() => data[idx] = val,
                        _ => return Err(()),
                    }
                    self.frames[f_idx].pc += 2;
                }
                // 0x52 iget / 0x54 iget-object
                0x52 | 0x54 => {
                    let va = ((w0 >> 8) & 0xF) as usize;
                    let vb = ((w0 >> 12) & 0xF) as usize;
                    let field_idx = insns[pc + 1] as usize;
                    let obj_ref = self.frames[f_idx].regs[vb];
                    let val = match self.heap.get(obj_ref as usize) {
                        Some(HeapObj::Instance { fields, .. }) => fields[field_idx % fields.len()],
                        _ => return Err(()),
                    };
                    self.frames[f_idx].regs[va] = val;
                    self.frames[f_idx].pc += 2;
                }
                // 0x59 iput / 0x5b iput-object
                0x59 | 0x5b => {
                    let va = ((w0 >> 8) & 0xF) as usize;
                    let vb = ((w0 >> 12) & 0xF) as usize;
                    let field_idx = insns[pc + 1] as usize;
                    let val = self.frames[f_idx].regs[va];
                    let obj_ref = self.frames[f_idx].regs[vb];
                    match self.heap.get_mut(obj_ref as usize) {
                        Some(HeapObj::Instance { fields, .. }) => {
                            let idx = field_idx % fields.len();
                            fields[idx] = val;
                        }
                        _ => return Err(()),
                    }
                    self.frames[f_idx].pc += 2;
                }
                // 0x60 sget / 0x67 sput
                0x60 => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let fid = insns[pc + 1] as usize;
                    self.frames[f_idx].regs[vaa] = self.statics[fid % self.statics.len()];
                    self.frames[f_idx].pc += 2;
                }
                0x67 => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let fid = insns[pc + 1] as usize;
                    let val = self.frames[f_idx].regs[vaa];
                    let len = self.statics.len();
                    self.statics[fid % len] = val;
                    self.frames[f_idx].pc += 2;
                }
                // 0x6e..0x71 invoke-virtual / invoke-super / invoke-direct / invoke-static
                0x6e..=0x71 => {
                    let count = ((w0 >> 12) & 0xF) as usize;
                    let g = ((w0 >> 8) & 0xF) as usize;
                    let mid = insns[pc + 1] as u32;
                    let w2 = insns[pc + 2];
                    let r_idxs = [
                        (w2 & 0xF) as usize,
                        ((w2 >> 4) & 0xF) as usize,
                        ((w2 >> 8) & 0xF) as usize,
                        ((w2 >> 12) & 0xF) as usize,
                        g,
                    ];
                    let mut args = Vec::with_capacity(count);
                    for i in 0..count {
                        args.push(self.frames[f_idx].regs[r_idxs[i]]);
                    }
                    // Advance caller pc BEFORE pushing callee frame (for return & exception unwinding!)
                    self.frames[f_idx].pc += 3;
                    let target_mid = match op {
                        0x6e => self.resolve_virtual(dex, args[0], mid)?,
                        0x6f => self.resolve_super(dex, self.frames[f_idx].class_def_idx, mid)?,
                        _ => mid,
                    };
                    self.push_frame(dex, target_mid, &args)?;
                }
                // 0x74..0x77 invoke-*/range
                0x74..=0x77 => {
                    let count = ((w0 >> 8) & 0xFF) as usize;
                    let mid = insns[pc + 1] as u32;
                    let first = insns[pc + 2] as usize;
                    let mut args = Vec::with_capacity(count);
                    for i in 0..count {
                        args.push(self.frames[f_idx].regs[first + i]);
                    }
                    self.frames[f_idx].pc += 3;
                    let target_mid = match op {
                        0x74 => self.resolve_virtual(dex, args[0], mid)?,
                        0x75 => self.resolve_super(dex, self.frames[f_idx].class_def_idx, mid)?,
                        _ => mid,
                    };
                    self.push_frame(dex, target_mid, &args)?;
                }
                // 0x7b neg-int, 0x7c not-int, 0x81 int-to-long, 0x84 long-to-int
                0x7b => {
                    let va = ((w0 >> 8) & 0xF) as usize;
                    let vb = ((w0 >> 12) & 0xF) as usize;
                    let v = self.frames[f_idx].regs[vb] as i32;
                    self.frames[f_idx].regs[va] = v.wrapping_neg() as u32;
                    self.frames[f_idx].pc += 1;
                }
                0x7c => {
                    let va = ((w0 >> 8) & 0xF) as usize;
                    let vb = ((w0 >> 12) & 0xF) as usize;
                    self.frames[f_idx].regs[va] = !self.frames[f_idx].regs[vb];
                    self.frames[f_idx].pc += 1;
                }
                0x81 => {
                    let va = ((w0 >> 8) & 0xF) as usize;
                    let vb = ((w0 >> 12) & 0xF) as usize;
                    let v = (self.frames[f_idx].regs[vb] as i32) as i64 as u64;
                    self.write_wide(f_idx, va, v);
                    self.frames[f_idx].pc += 1;
                }
                0x84 => {
                    let va = ((w0 >> 8) & 0xF) as usize;
                    let vb = ((w0 >> 12) & 0xF) as usize;
                    let v = self.read_wide(f_idx, vb) as u32;
                    self.frames[f_idx].regs[va] = v;
                    self.frames[f_idx].pc += 1;
                }
                // 0x90..0x9a int binop vAA, vBB, vCC
                0x90..=0x9a => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let w1 = insns[pc + 1];
                    let a = self.frames[f_idx].regs[(w1 & 0xFF) as usize] as i32;
                    let b = self.frames[f_idx].regs[((w1 >> 8) & 0xFF) as usize] as i32;
                    let res = exec_int_binop(op - 0x90, a, b)?;
                    self.frames[f_idx].regs[vaa] = res as u32;
                    self.frames[f_idx].pc += 2;
                }
                // 0x9b..0xa5 long binop vAA, vBB, vCC (wide register pairs!)
                0x9b..=0xa5 => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let w1 = insns[pc + 1];
                    let vbb = (w1 & 0xFF) as usize;
                    let vcc = ((w1 >> 8) & 0xFF) as usize;
                    let a = self.read_wide(f_idx, vbb) as i64;
                    let b = self.read_wide(f_idx, vcc) as i64;
                    let res = exec_long_binop(op - 0x9b, a, b)?;
                    self.write_wide(f_idx, vaa, res as u64);
                    self.frames[f_idx].pc += 2;
                }
                // 0xb0..0xba int binop/2addr vA, vB
                0xb0..=0xba => {
                    let va = ((w0 >> 8) & 0xF) as usize;
                    let vb = ((w0 >> 12) & 0xF) as usize;
                    let a = self.frames[f_idx].regs[va] as i32;
                    let b = self.frames[f_idx].regs[vb] as i32;
                    let res = exec_int_binop(op - 0xb0, a, b)?;
                    self.frames[f_idx].regs[va] = res as u32;
                    self.frames[f_idx].pc += 1;
                }
                // 0xd0..0xd7 int binop/lit16 vA, vB, #+CCCC
                0xd0..=0xd7 => {
                    let va = ((w0 >> 8) & 0xF) as usize;
                    let vb = ((w0 >> 12) & 0xF) as usize;
                    let a = self.frames[f_idx].regs[vb] as i32;
                    let b = (insns[pc + 1] as i16) as i32;
                    let res = if op == 0xd1 {
                        b.wrapping_sub(a)
                    } else {
                        exec_int_binop(op - 0xd0, a, b)?
                    };
                    self.frames[f_idx].regs[va] = res as u32;
                    self.frames[f_idx].pc += 2;
                }
                // 0xd8..0xe2 int binop/lit8 vAA, vBB, #+CC
                0xd8..=0xe2 => {
                    let vaa = ((w0 >> 8) & 0xFF) as usize;
                    let w1 = insns[pc + 1];
                    let vbb = (w1 & 0xFF) as usize;
                    let lit = ((w1 >> 8) as u8) as i8 as i32;
                    let a = self.frames[f_idx].regs[vbb] as i32;
                    let res = if op == 0xd9 {
                        lit.wrapping_sub(a)
                    } else {
                        exec_int_binop(op - 0xd8, a, lit)?
                    };
                    self.frames[f_idx].regs[vaa] = res as u32;
                    self.frames[f_idx].pc += 2;
                }
                _ => return Err(()),
            }
        }

        Ok((self.result_lo as u64) | ((self.result_hi as u64) << 32))
    }

    #[inline]
    fn read_wide(&self, f_idx: usize, reg: usize) -> u64 {
        let r = &self.frames[f_idx].regs;
        (r[reg] as u64) | ((r[reg + 1] as u64) << 32)
    }

    #[inline]
    fn write_wide(&mut self, f_idx: usize, reg: usize, val: u64) {
        let r = &mut self.frames[f_idx].regs;
        r[reg] = val as u32;
        r[reg + 1] = (val >> 32) as u32;
    }
}

#[inline]
fn exec_int_binop(kind: u8, a: i32, b: i32) -> Result<i32, ()> {
    Ok(match kind {
        0 => a.wrapping_add(b),
        1 => a.wrapping_sub(b),
        2 => a.wrapping_mul(b),
        3 => {
            if b == 0 {
                return Err(());
            }
            a.wrapping_div(b)
        }
        4 => {
            if b == 0 {
                return Err(());
            }
            a.wrapping_rem(b)
        }
        5 => a & b,
        6 => a | b,
        7 => a ^ b,
        8 => a.wrapping_shl((b as u32) & 31),
        9 => a.wrapping_shr((b as u32) & 31),
        10 => ((a as u32).wrapping_shr((b as u32) & 31)) as i32,
        _ => return Err(()),
    })
}

#[inline]
fn exec_long_binop(kind: u8, a: i64, b: i64) -> Result<i64, ()> {
    Ok(match kind {
        0 => a.wrapping_add(b),
        1 => a.wrapping_sub(b),
        2 => a.wrapping_mul(b),
        3 => {
            if b == 0 {
                return Err(());
            }
            a.wrapping_div(b)
        }
        4 => {
            if b == 0 {
                return Err(());
            }
            a.wrapping_rem(b)
        }
        5 => a & b,
        6 => a | b,
        7 => a ^ b,
        8 => a.wrapping_shl((b as u32) & 63),
        9 => a.wrapping_shr((b as u32) & 63),
        10 => ((a as u64).wrapping_shr((b as u32) & 63)) as i64,
        _ => return Err(()),
    })
}
