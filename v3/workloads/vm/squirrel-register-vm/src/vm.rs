use rustc_hash::FxHashMap;
use smallvec::SmallVec;
use xxhash_rust::xxh64::xxh64;

use crate::bytecode::*;
use crate::value::*;

#[repr(C)]
pub struct SqDispatchCtx {
    pub pc: u32,
    pub base: u32,
    pub code_ptr: u32,
    pub code_len: u32,
    pub regs_ptr: u32,
    pub halted: u32,
    pub dispatch_count: u32,
    pub tailcall_count: u32,
}

pub struct CallFrame {
    pub closure_id: u32,
    pub proto_id: u32,
    pub base: u32,
    pub pc: u32,
    pub out_reg: u8,
    pub is_gen_entry: bool,
    pub gen_id: Option<u32>,
}

pub struct SqVm {
    pub regs: Vec<SqReg>,
    pub frames: Vec<CallFrame>,
    pub protos: Vec<SqProto>,
    pub strings: Vec<String>,
    pub str_intern: FxHashMap<String, u32>,
    pub heap: Vec<HeapSlot>,
    pub free_slots: Vec<u32>,
    pub root_table_id: u32,
    pub ctx: SqDispatchCtx,

    // Telemetry
    pub gc_cycles: u32,
    pub gc_reclaimed: u32,
    pub weak_nullified: u32,
    pub yields: u32,
    pub resumes: u32,
    pub delegate_hits: u32,
    pub metamethod_calls: u32,
    pub last_return: SqReg,

    // Pre-interned metamethod / special keys
    pub key_add: u32,
    pub key_get: u32,
    pub key_set: u32,
}

static mut ACTIVE_VM: *mut SqVm = core::ptr::null_mut();

#[link(wasm_import_module = "sq_rt")]
extern "C" {
    fn sq_vm_run(ctx_ptr: u32) -> i32;
}

#[no_mangle]
pub extern "C" fn sq_exec_slow(ctx_ptr: u32, insn: u32) {
    unsafe {
        let vm = &mut *ACTIVE_VM;
        debug_assert_eq!(ctx_ptr, (&mut vm.ctx as *mut SqDispatchCtx) as u32);
        vm.exec_slow(insn);
    }
}

impl SqVm {
    pub fn new(protos: Vec<SqProto>) -> Self {
        let mut vm = Self {
            regs: vec![SqReg::null(); 2048],
            frames: Vec::with_capacity(64),
            protos,
            strings: Vec::with_capacity(128),
            str_intern: FxHashMap::default(),
            heap: Vec::with_capacity(512),
            free_slots: Vec::with_capacity(64),
            root_table_id: 0,
            ctx: SqDispatchCtx {
                pc: 0,
                base: 0,
                code_ptr: 0,
                code_len: 0,
                regs_ptr: 0,
                halted: 0,
                dispatch_count: 0,
                tailcall_count: 0,
            },
            gc_cycles: 0,
            gc_reclaimed: 0,
            weak_nullified: 0,
            yields: 0,
            resumes: 0,
            delegate_hits: 0,
            metamethod_calls: 0,
            last_return: SqReg::null(),
            key_add: 0,
            key_get: 0,
            key_set: 0,
        };
        vm.key_add = vm.intern_str("_add");
        vm.key_get = vm.intern_str("_get");
        vm.key_set = vm.intern_str("_set");
        let root_id = vm.alloc_obj(HeapObject::Table(SqTable {
            slots: FxHashMap::default(),
            delegate: None,
        }));
        vm.root_table_id = root_id;
        vm
    }

    pub fn intern_str(&mut self, s: &str) -> u32 {
        if let Some(&id) = self.str_intern.get(s) {
            return id;
        }
        let id = self.strings.len() as u32;
        let owned = s.to_string();
        self.strings.push(owned.clone());
        self.str_intern.insert(owned, id);
        id
    }

    pub fn alloc_obj(&mut self, obj: HeapObject) -> u32 {
        if let Some(id) = self.free_slots.pop() {
            let slot = &mut self.heap[id as usize];
            slot.flags = ObjFlags::ALIVE;
            slot.obj = Some(obj);
            id
        } else {
            let id = self.heap.len() as u32;
            self.heap.push(HeapSlot {
                flags: ObjFlags::ALIVE,
                obj: Some(obj),
            });
            id
        }
    }

    #[inline(always)]
    fn reg(&self, idx: u8) -> SqReg {
        self.regs[self.ctx.base as usize + idx as usize]
    }

    #[inline(always)]
    fn set_reg(&mut self, idx: u8, v: SqReg) {
        self.regs[self.ctx.base as usize + idx as usize] = v;
    }

    fn sync_ctx_to_top_frame(&mut self) {
        if let Some(top) = self.frames.last() {
            let proto = &self.protos[top.proto_id as usize];
            self.ctx.pc = top.pc;
            self.ctx.base = top.base;
            self.ctx.code_ptr = proto.code.as_ptr() as u32;
            self.ctx.code_len = proto.code.len() as u32;
            self.ctx.regs_ptr = self.regs.as_mut_ptr() as u32;
        } else {
            self.ctx.halted = 1;
        }
    }

    pub fn run_entry(&mut self, entry_proto: u32) -> SqReg {
        let closure_id = self.alloc_obj(HeapObject::Closure(SqClosure {
            proto_id: entry_proto,
            upvals: SmallVec::new(),
        }));
        self.frames.clear();
        self.frames.push(CallFrame {
            closure_id,
            proto_id: entry_proto,
            base: 0,
            pc: 0,
            out_reg: 0,
            is_gen_entry: false,
            gen_id: None,
        });
        self.ctx.halted = 0;
        self.sync_ctx_to_top_frame();

        unsafe {
            ACTIVE_VM = self as *mut SqVm;
            let ctx_ptr = (&mut self.ctx as *mut SqDispatchCtx) as u32;
            let _ = sq_vm_run(ctx_ptr);
            ACTIVE_VM = core::ptr::null_mut();
        }
        self.last_return
    }

    fn get_table_slot(&mut self, mut tbl_id: u32, key: SlotKey) -> SqReg {
        for depth in 0..16 {
            if let Some(HeapObject::Table(t)) = self.heap.get(tbl_id as usize).and_then(|s| s.obj.as_ref()) {
                if let Some(&val) = t.slots.get(&key) {
                    if depth > 0 {
                        self.delegate_hits += 1;
                    }
                    return val;
                }
                if let Some(del) = t.delegate {
                    tbl_id = del;
                    continue;
                }
            }
            break;
        }
        SqReg::null()
    }

    fn get_class_member(&mut self, mut cls_id: u32, str_id: u32) -> SqReg {
        for depth in 0..16 {
            if let Some(HeapObject::Class(c)) = self.heap.get(cls_id as usize).and_then(|s| s.obj.as_ref()) {
                if let Some(&val) = c.members.get(&str_id) {
                    if depth > 0 {
                        self.delegate_hits += 1;
                    }
                    return val;
                }
                if let Some(base) = c.base {
                    cls_id = base;
                    continue;
                }
            }
            break;
        }
        SqReg::null()
    }

    fn get_class_metamethod(&self, mut cls_id: u32, key_id: u32) -> Option<SqReg> {
        for _ in 0..16 {
            if let Some(HeapObject::Class(c)) = self.heap.get(cls_id as usize).and_then(|s| s.obj.as_ref()) {
                if let Some(&val) = c.metamethods.get(&key_id) {
                    return Some(val);
                }
                if let Some(base) = c.base {
                    cls_id = base;
                    continue;
                }
            }
            break;
        }
        None
    }

    fn slot_key_from_reg(&mut self, k: SqReg) -> Option<SlotKey> {
        match k.tag {
            TAG_STR => Some(SlotKey::Str(k.as_id())),
            TAG_INT => Some(SlotKey::Int((k.payload as i64) as i32)),
            _ => None,
        }
    }

    fn exec_add_slow(&mut self, a0: u8, lhs: SqReg, rhs: SqReg) {
        if lhs.tag == TAG_FLOAT || rhs.tag == TAG_FLOAT {
            if let (Some(a), Some(b)) = (lhs.as_float(), rhs.as_float()) {
                self.set_reg(a0, SqReg::float(a + b));
                return;
            }
        }
        if lhs.tag == TAG_INSTANCE {
            let cls_id = match self.heap.get(lhs.as_id() as usize).and_then(|s| s.obj.as_ref()) {
                Some(HeapObject::Instance(inst)) => Some(inst.class_id),
                _ => None,
            };
            if let Some(cid) = cls_id {
                if let Some(mm) = self.get_class_metamethod(cid, self.key_add) {
                    if mm.tag == TAG_CLOSURE {
                        self.metamethod_calls += 1;
                        let call_base = self.ctx.base + self.protos[self.frames.last().unwrap().proto_id as usize].nregs as u32;
                        self.regs[call_base as usize] = lhs;
                        self.regs[call_base as usize + 1] = rhs;
                        self.enter_closure(mm.as_id(), call_base, 2, a0, false);
                        return;
                    }
                }
            }
        }
        if lhs.tag == TAG_TABLE {
            let mm = self.get_table_slot(lhs.as_id(), SlotKey::Str(self.key_add));
            if mm.tag == TAG_CLOSURE {
                self.metamethod_calls += 1;
                let call_base = self.ctx.base + self.protos[self.frames.last().unwrap().proto_id as usize].nregs as u32;
                self.regs[call_base as usize] = lhs;
                self.regs[call_base as usize + 1] = rhs;
                self.enter_closure(mm.as_id(), call_base, 2, a0, false);
                return;
            }
        }
        self.set_reg(a0, SqReg::null());
    }

    fn enter_closure(&mut self, closure_id: u32, new_base: u32, nargs: u8, out_reg: u8, is_tail: bool) {
        let proto_id = match self.heap.get(closure_id as usize).and_then(|s| s.obj.as_ref()) {
            Some(HeapObject::Closure(c)) => c.proto_id,
            _ => return,
        };
        let nregs = self.protos[proto_id as usize].nregs as u32;
        if is_tail && !self.frames.is_empty() {
            let cur_base = self.frames.last().unwrap().base;
            let cur_out = self.frames.last().unwrap().out_reg;
            let is_gen_entry = self.frames.last().unwrap().is_gen_entry;
            let gen_id = self.frames.last().unwrap().gen_id;
            for i in 0..nargs as usize {
                self.regs[cur_base as usize + i] = self.regs[new_base as usize + i];
            }
            for i in (nargs as usize)..(nregs as usize) {
                self.regs[cur_base as usize + i] = SqReg::null();
            }
            let top = self.frames.last_mut().unwrap();
            top.closure_id = closure_id;
            top.proto_id = proto_id;
            top.pc = 0;
            top.out_reg = cur_out;
            top.is_gen_entry = is_gen_entry;
            top.gen_id = gen_id;
            self.ctx.tailcall_count += 1;
        } else {
            if let Some(top) = self.frames.last_mut() {
                top.pc = self.ctx.pc;
            }
            for i in (nargs as usize)..(nregs as usize) {
                if (new_base as usize + i) < self.regs.len() {
                    self.regs[new_base as usize + i] = SqReg::null();
                }
            }
            self.frames.push(CallFrame {
                closure_id,
                proto_id,
                base: new_base,
                pc: 0,
                out_reg,
                is_gen_entry: false,
                gen_id: None,
            });
        }
        self.sync_ctx_to_top_frame();
    }

    pub fn run_gc(&mut self) -> u32 {
        self.gc_cycles += 1;
        for slot in &mut self.heap {
            slot.flags.remove(ObjFlags::MARKED);
        }
        let mut worklist: Vec<u32> = Vec::with_capacity(64);
        worklist.push(self.root_table_id);

        // Roots from active register stack up to top frame end
        let max_reg = self
            .frames
            .last()
            .map(|f| f.base as usize + self.protos[f.proto_id as usize].nregs as usize)
            .unwrap_or(0)
            .min(self.regs.len());
        for r in &self.regs[..max_reg] {
            if r.tag >= TAG_TABLE && r.tag <= TAG_WEAKREF {
                worklist.push(r.as_id());
            }
        }
        for f in &self.frames {
            worklist.push(f.closure_id);
            if let Some(gid) = f.gen_id {
                worklist.push(gid);
            }
        }

        while let Some(id) = worklist.pop() {
            let idx = id as usize;
            if idx >= self.heap.len() {
                continue;
            }
            if self.heap[idx].flags.contains(ObjFlags::MARKED) || self.heap[idx].obj.is_none() {
                continue;
            }
            self.heap[idx].flags.insert(ObjFlags::MARKED);
            match self.heap[idx].obj.as_ref().unwrap() {
                HeapObject::Table(t) => {
                    if let Some(d) = t.delegate {
                        worklist.push(d);
                    }
                    for v in t.slots.values() {
                        if v.tag >= TAG_TABLE && v.tag <= TAG_WEAKREF {
                            worklist.push(v.as_id());
                        }
                    }
                }
                HeapObject::Array(arr) => {
                    for v in arr {
                        if v.tag >= TAG_TABLE && v.tag <= TAG_WEAKREF {
                            worklist.push(v.as_id());
                        }
                    }
                }
                HeapObject::Class(c) => {
                    if let Some(b) = c.base {
                        worklist.push(b);
                    }
                    for v in c.members.values() {
                        if v.tag >= TAG_TABLE && v.tag <= TAG_WEAKREF {
                            worklist.push(v.as_id());
                        }
                    }
                    for v in c.metamethods.values() {
                        if v.tag >= TAG_TABLE && v.tag <= TAG_WEAKREF {
                            worklist.push(v.as_id());
                        }
                    }
                }
                HeapObject::Instance(inst) => {
                    worklist.push(inst.class_id);
                    for v in inst.fields.values() {
                        if v.tag >= TAG_TABLE && v.tag <= TAG_WEAKREF {
                            worklist.push(v.as_id());
                        }
                    }
                }
                HeapObject::Closure(cl) => {
                    for v in &cl.upvals {
                        if v.tag >= TAG_TABLE && v.tag <= TAG_WEAKREF {
                            worklist.push(v.as_id());
                        }
                    }
                }
                HeapObject::Generator(g) => {
                    worklist.push(g.closure_id);
                    for v in &g.saved_regs {
                        if v.tag >= TAG_TABLE && v.tag <= TAG_WEAKREF {
                            worklist.push(v.as_id());
                        }
                    }
                }
                HeapObject::WeakRef(_) => {
                    // WeakRefs intentionally do NOT mark their target!
                }
            }
        }

        let mut reclaimed = 0u32;
        for id in 0..self.heap.len() {
            if self.heap[id].obj.is_some() && !self.heap[id].flags.contains(ObjFlags::MARKED) {
                self.heap[id].obj = None;
                self.heap[id].flags = ObjFlags::empty();
                self.free_slots.push(id as u32);
                reclaimed += 1;
            }
        }
        // Invalidate weak refs pointing to dead targets
        for id in 0..self.heap.len() {
            let dead_target = match self.heap[id].obj.as_ref() {
                Some(HeapObject::WeakRef(w)) if w.target_tag >= TAG_TABLE => {
                    let tid = w.target_id as usize;
                    tid >= self.heap.len()
                        || self.heap[tid].obj.is_none()
                        || !self.heap[tid].flags.contains(ObjFlags::MARKED)
                }
                _ => false,
            };
            if dead_target {
                if let Some(HeapObject::WeakRef(w)) = self.heap[id].obj.as_mut() {
                    w.target_tag = TAG_NULL;
                    w.target_id = 0;
                    self.weak_nullified += 1;
                }
            }
        }
        self.gc_reclaimed += reclaimed;
        reclaimed
    }

    pub fn exec_slow(&mut self, insn: u32) {
        let op = (insn & 0xff) as u8;
        let a0 = ((insn >> 8) & 0xff) as u8;
        let a1 = ((insn >> 16) & 0xff) as u8;
        let a2 = ((insn >> 24) & 0xff) as u8;
        let u16_val = ((insn >> 16) & 0xffff) as u16;

        match op {
            OP_LOADNULLS => {
                for i in 0..a1 {
                    self.set_reg(a0 + i, SqReg::null());
                }
            }
            OP_LOADK => {
                let proto_id = self.frames.last().unwrap().proto_id as usize;
                let kval = self.protos[proto_id].consts[u16_val as usize].clone();
                let reg_val = match kval {
                    SqConst::Int(v) => SqReg::int(v),
                    SqConst::Float(v) => SqReg::float(v),
                    SqConst::Str(s) => {
                        let sid = self.intern_str(&s);
                        SqReg::obj(TAG_STR, sid)
                    }
                };
                self.set_reg(a0, reg_val);
            }
            OP_LOADROOT => {
                self.set_reg(a0, SqReg::obj(TAG_TABLE, self.root_table_id));
            }
            OP_ADD => {
                let l = self.reg(a1);
                let r = self.reg(a2);
                self.exec_add_slow(a0, l, r);
            }
            OP_SUB => {
                let l = self.reg(a1).as_float().unwrap_or(0.0);
                let r = self.reg(a2).as_float().unwrap_or(0.0);
                self.set_reg(a0, SqReg::float(l - r));
            }
            OP_MUL => {
                let l = self.reg(a1).as_float().unwrap_or(0.0);
                let r = self.reg(a2).as_float().unwrap_or(0.0);
                self.set_reg(a0, SqReg::float(l * r));
            }
            OP_DIV => {
                let l = self.reg(a1);
                let r = self.reg(a2);
                if let (Some(a), Some(b)) = (l.as_int(), r.as_int()) {
                    self.set_reg(a0, SqReg::int(if b != 0 { a / b } else { 0 }));
                } else {
                    let fa = l.as_float().unwrap_or(0.0);
                    let fb = r.as_float().unwrap_or(1.0);
                    self.set_reg(a0, SqReg::float(fa / fb));
                }
            }
            OP_MOD => {
                let l = self.reg(a1).as_int().unwrap_or(0);
                let r = self.reg(a2).as_int().unwrap_or(1);
                self.set_reg(a0, SqReg::int(if r != 0 { l % r } else { 0 }));
            }
            OP_EQ => {
                let l = self.reg(a1);
                let r = self.reg(a2);
                self.set_reg(a0, SqReg::bool_val(l.eq_val(r)));
            }
            OP_LT => {
                let l = self.reg(a1).as_float().unwrap_or(0.0);
                let r = self.reg(a2).as_float().unwrap_or(0.0);
                self.set_reg(a0, SqReg::bool_val(l < r));
            }
            OP_LE => {
                let l = self.reg(a1).as_float().unwrap_or(0.0);
                let r = self.reg(a2).as_float().unwrap_or(0.0);
                self.set_reg(a0, SqReg::bool_val(l <= r));
            }
            OP_NEWTABLE => {
                let tid = self.alloc_obj(HeapObject::Table(SqTable {
                    slots: FxHashMap::default(),
                    delegate: None,
                }));
                self.set_reg(a0, SqReg::obj(TAG_TABLE, tid));
            }
            OP_NEWARRAY => {
                let aid = self.alloc_obj(HeapObject::Array(Vec::with_capacity(a1 as usize)));
                self.set_reg(a0, SqReg::obj(TAG_ARRAY, aid));
            }
            OP_NEWCLASS => {
                let base_reg = self.reg(a1);
                let base = if base_reg.tag == TAG_CLASS {
                    Some(base_reg.as_id())
                } else {
                    None
                };
                let cid = self.alloc_obj(HeapObject::Class(SqClass {
                    base,
                    members: FxHashMap::default(),
                    metamethods: FxHashMap::default(),
                }));
                self.set_reg(a0, SqReg::obj(TAG_CLASS, cid));
            }
            OP_INSTANTIATE => {
                let cls_reg = self.reg(a1);
                if cls_reg.tag == TAG_CLASS {
                    let iid = self.alloc_obj(HeapObject::Instance(SqInstance {
                        class_id: cls_reg.as_id(),
                        fields: FxHashMap::default(),
                    }));
                    self.set_reg(a0, SqReg::obj(TAG_INSTANCE, iid));
                } else {
                    self.set_reg(a0, SqReg::null());
                }
            }
            OP_NEWSLOT | OP_SET => {
                let target = self.reg(a0);
                let key = self.reg(a1);
                let val = self.reg(a2);
                match target.tag {
                    TAG_TABLE => {
                        if let Some(sk) = self.slot_key_from_reg(key) {
                            if let Some(HeapObject::Table(t)) =
                                self.heap.get_mut(target.as_id() as usize).and_then(|s| s.obj.as_mut())
                            {
                                t.slots.insert(sk, val);
                            }
                        }
                    }
                    TAG_ARRAY => {
                        if let Some(idx) = key.as_int() {
                            if let Some(HeapObject::Array(arr)) =
                                self.heap.get_mut(target.as_id() as usize).and_then(|s| s.obj.as_mut())
                            {
                                if idx >= 0 && (idx as usize) < arr.len() {
                                    arr[idx as usize] = val;
                                }
                            }
                        }
                    }
                    TAG_CLASS => {
                        if key.tag == TAG_STR {
                            let sid = key.as_id();
                            let is_mm = sid == self.key_add || sid == self.key_get || sid == self.key_set;
                            if let Some(HeapObject::Class(c)) =
                                self.heap.get_mut(target.as_id() as usize).and_then(|s| s.obj.as_mut())
                            {
                                if is_mm {
                                    c.metamethods.insert(sid, val);
                                } else {
                                    c.members.insert(sid, val);
                                }
                            }
                        }
                    }
                    TAG_INSTANCE => {
                        if key.tag == TAG_STR {
                            if let Some(HeapObject::Instance(inst)) =
                                self.heap.get_mut(target.as_id() as usize).and_then(|s| s.obj.as_mut())
                            {
                                inst.fields.insert(key.as_id(), val);
                            }
                        }
                    }
                    _ => {}
                }
            }
            OP_GET => {
                let target = self.reg(a1);
                let key = self.reg(a2);
                let res = match target.tag {
                    TAG_TABLE => {
                        if let Some(sk) = self.slot_key_from_reg(key) {
                            self.get_table_slot(target.as_id(), sk)
                        } else {
                            SqReg::null()
                        }
                    }
                    TAG_ARRAY => {
                        if let Some(idx) = key.as_int() {
                            if let Some(HeapObject::Array(arr)) =
                                self.heap.get(target.as_id() as usize).and_then(|s| s.obj.as_ref())
                            {
                                if idx >= 0 && (idx as usize) < arr.len() {
                                    arr[idx as usize]
                                } else {
                                    SqReg::null()
                                }
                            } else {
                                SqReg::null()
                            }
                        } else {
                            SqReg::null()
                        }
                    }
                    TAG_CLASS => {
                        if key.tag == TAG_STR {
                            self.get_class_member(target.as_id(), key.as_id())
                        } else {
                            SqReg::null()
                        }
                    }
                    TAG_INSTANCE => {
                        if key.tag == TAG_STR {
                            let sid = key.as_id();
                            let (field_val, cls_id) = match self.heap.get(target.as_id() as usize).and_then(|s| s.obj.as_ref()) {
                                Some(HeapObject::Instance(inst)) => (inst.fields.get(&sid).copied(), Some(inst.class_id)),
                                _ => (None, None),
                            };
                            if let Some(v) = field_val {
                                v
                            } else if let Some(cid) = cls_id {
                                self.get_class_member(cid, sid)
                            } else {
                                SqReg::null()
                            }
                        } else {
                            SqReg::null()
                        }
                    }
                    _ => SqReg::null(),
                };
                self.set_reg(a0, res);
            }
            OP_DELETE => {
                let target = self.reg(a1);
                let key = self.reg(a2);
                let mut deleted = SqReg::null();
                if target.tag == TAG_TABLE {
                    if let Some(sk) = self.slot_key_from_reg(key) {
                        if let Some(HeapObject::Table(t)) =
                            self.heap.get_mut(target.as_id() as usize).and_then(|s| s.obj.as_mut())
                        {
                            if let Some(v) = t.slots.remove(&sk) {
                                deleted = v;
                            }
                        }
                    }
                }
                self.set_reg(a0, deleted);
            }
            OP_SETDELEGATE => {
                let target = self.reg(a0);
                let del = self.reg(a1);
                if target.tag == TAG_TABLE {
                    let del_opt = if del.tag == TAG_TABLE { Some(del.as_id()) } else { None };
                    if let Some(HeapObject::Table(t)) =
                        self.heap.get_mut(target.as_id() as usize).and_then(|s| s.obj.as_mut())
                    {
                        t.delegate = del_opt;
                    }
                }
            }
            OP_GETDELEGATE => {
                let target = self.reg(a1);
                let res = if target.tag == TAG_TABLE {
                    match self.heap.get(target.as_id() as usize).and_then(|s| s.obj.as_ref()) {
                        Some(HeapObject::Table(t)) => match t.delegate {
                            Some(d) => SqReg::obj(TAG_TABLE, d),
                            None => SqReg::null(),
                        },
                        _ => SqReg::null(),
                    }
                } else {
                    SqReg::null()
                };
                self.set_reg(a0, res);
            }
            OP_CLOSURE => {
                let proto_id = u16_val as u32;
                let descs = self.protos[proto_id as usize].upvals.clone();
                let mut upvals: SmallVec<[SqReg; 8]> = SmallVec::new();
                let cur_cl_id = self.frames.last().unwrap().closure_id;
                for d in descs {
                    if d.is_local {
                        upvals.push(self.reg(d.index));
                    } else if let Some(HeapObject::Closure(parent_cl)) =
                        self.heap.get(cur_cl_id as usize).and_then(|s| s.obj.as_ref())
                    {
                        upvals.push(parent_cl.upvals[d.index as usize]);
                    } else {
                        upvals.push(SqReg::null());
                    }
                }
                let cid = self.alloc_obj(HeapObject::Closure(SqClosure { proto_id, upvals }));
                self.set_reg(a0, SqReg::obj(TAG_CLOSURE, cid));
            }
            OP_CALL => {
                let callee = self.reg(a1);
                if callee.tag == TAG_CLOSURE {
                    let new_base = self.ctx.base + a1 as u32 + 1;
                    self.enter_closure(callee.as_id(), new_base, a2, a0, false);
                } else {
                    self.set_reg(a0, SqReg::null());
                }
            }
            OP_TAILCALL => {
                let callee = self.reg(a1);
                if callee.tag == TAG_CLOSURE {
                    let new_base = self.ctx.base + a1 as u32 + 1;
                    self.enter_closure(callee.as_id(), new_base, a2, a0, true);
                } else {
                    self.set_reg(a0, SqReg::null());
                }
            }
            OP_RETURN => {
                let ret_val = self.reg(a0);
                let popped = self.frames.pop().unwrap();
                if popped.is_gen_entry {
                    if let Some(gid) = popped.gen_id {
                        if let Some(HeapObject::Generator(g)) =
                            self.heap.get_mut(gid as usize).and_then(|s| s.obj.as_mut())
                        {
                            g.status = GenStatus::Dead;
                        }
                    }
                }
                if let Some(caller) = self.frames.last() {
                    let dst_idx = caller.base as usize + popped.out_reg as usize;
                    self.regs[dst_idx] = ret_val;
                    self.sync_ctx_to_top_frame();
                } else {
                    self.last_return = ret_val;
                    self.ctx.halted = 1;
                }
            }
            OP_NEWGEN => {
                let cl_reg = self.reg(a1);
                if cl_reg.tag == TAG_CLOSURE {
                    let cl_id = cl_reg.as_id();
                    let pid = match self.heap.get(cl_id as usize).and_then(|s| s.obj.as_ref()) {
                        Some(HeapObject::Closure(c)) => c.proto_id,
                        _ => 0,
                    };
                    let nregs = self.protos[pid as usize].nregs as usize;
                    let mut saved = vec![SqReg::null(); nregs];
                    for i in 0..(a2 as usize).min(nregs) {
                        saved[i] = self.reg(a1 + 1 + i as u8);
                    }
                    let gid = self.alloc_obj(HeapObject::Generator(SqGenerator {
                        status: GenStatus::Suspended,
                        closure_id: cl_id,
                        pc: 0,
                        saved_regs: saved,
                        yield_out_reg: 0,
                    }));
                    self.set_reg(a0, SqReg::obj(TAG_GENERATOR, gid));
                } else {
                    self.set_reg(a0, SqReg::null());
                }
            }
            OP_YIELD => {
                self.yields += 1;
                let yielded = self.reg(a0);
                // Save current generator state and unwind until generator entry frame
                let cur_pc = self.ctx.pc;
                if let Some(top) = self.frames.last_mut() {
                    top.pc = cur_pc;
                }
                let mut popped_gen: Option<u32> = None;
                let mut out_reg = 0u8;
                if let Some(top) = self.frames.last() {
                    if top.is_gen_entry {
                        popped_gen = top.gen_id;
                        let nregs = self.protos[top.proto_id as usize].nregs as usize;
                        let base = top.base as usize;
                        let pc = top.pc;
                        if let Some(gid) = popped_gen {
                            if let Some(HeapObject::Generator(g)) =
                                self.heap.get_mut(gid as usize).and_then(|s| s.obj.as_mut())
                            {
                                g.status = GenStatus::Suspended;
                                g.pc = pc;
                                g.yield_out_reg = a1;
                                g.saved_regs.clear();
                                g.saved_regs.extend_from_slice(&self.regs[base..base + nregs]);
                            }
                        }
                        out_reg = top.out_reg;
                        self.frames.pop();
                    }
                }
                if popped_gen.is_some() {
                    if let Some(caller) = self.frames.last() {
                        let dst_idx = caller.base as usize + out_reg as usize;
                        self.regs[dst_idx] = yielded;
                        self.sync_ctx_to_top_frame();
                    } else {
                        self.last_return = yielded;
                        self.ctx.halted = 1;
                    }
                }
            }
            OP_RESUME => {
                let gen_reg = self.reg(a1);
                let send_val = self.reg(a2);
                if gen_reg.tag == TAG_GENERATOR {
                    let gid = gen_reg.as_id();
                    let (can_resume, cl_id, pc, saved, y_out) = match self.heap.get_mut(gid as usize).and_then(|s| s.obj.as_mut()) {
                        Some(HeapObject::Generator(g)) if g.status == GenStatus::Suspended => {
                            g.status = GenStatus::Running;
                            (true, g.closure_id, g.pc, g.saved_regs.clone(), g.yield_out_reg)
                        }
                        _ => (false, 0, 0, Vec::new(), 0),
                    };
                    if can_resume {
                        self.resumes += 1;
                        let pid = match self.heap.get(cl_id as usize).and_then(|s| s.obj.as_ref()) {
                            Some(HeapObject::Closure(c)) => c.proto_id,
                            _ => 0,
                        };
                        if let Some(top) = self.frames.last_mut() {
                            top.pc = self.ctx.pc;
                        }
                        let new_base = self.frames.last().map(|f| f.base + self.protos[f.proto_id as usize].nregs as u32).unwrap_or(0);
                        for (i, r) in saved.iter().enumerate() {
                            self.regs[new_base as usize + i] = *r;
                        }
                        if pc > 0 {
                            self.regs[new_base as usize + y_out as usize] = send_val;
                        }
                        self.frames.push(CallFrame {
                            closure_id: cl_id,
                            proto_id: pid,
                            base: new_base,
                            pc,
                            out_reg: a0,
                            is_gen_entry: true,
                            gen_id: Some(gid),
                        });
                        self.sync_ctx_to_top_frame();
                        return;
                    }
                }
                self.set_reg(a0, SqReg::null());
            }
            OP_WEAKREF => {
                let target = self.reg(a1);
                let wid = self.alloc_obj(HeapObject::WeakRef(SqWeakRef {
                    target_tag: target.tag,
                    target_id: target.as_id(),
                }));
                self.set_reg(a0, SqReg::obj(TAG_WEAKREF, wid));
            }
            OP_DEREFWEAK => {
                let wreg = self.reg(a1);
                let res = if wreg.tag == TAG_WEAKREF {
                    match self.heap.get(wreg.as_id() as usize).and_then(|s| s.obj.as_ref()) {
                        Some(HeapObject::WeakRef(w)) if w.target_tag != TAG_NULL => {
                            SqReg::obj(w.target_tag, w.target_id)
                        }
                        _ => SqReg::null(),
                    }
                } else {
                    SqReg::null()
                };
                self.set_reg(a0, res);
            }
            OP_GETUPVAL => {
                let cl_id = self.frames.last().unwrap().closure_id;
                let val = match self.heap.get(cl_id as usize).and_then(|s| s.obj.as_ref()) {
                    Some(HeapObject::Closure(c)) => c.upvals.get(a1 as usize).copied().unwrap_or(SqReg::null()),
                    _ => SqReg::null(),
                };
                self.set_reg(a0, val);
            }
            OP_SETUPVAL => {
                let val = self.reg(a0);
                let cl_id = self.frames.last().unwrap().closure_id;
                if let Some(HeapObject::Closure(c)) =
                    self.heap.get_mut(cl_id as usize).and_then(|s| s.obj.as_mut())
                {
                    if (a1 as usize) < c.upvals.len() {
                        c.upvals[a1 as usize] = val;
                    }
                }
            }
            OP_APPEND => {
                let arr_reg = self.reg(a0);
                let val = self.reg(a1);
                if arr_reg.tag == TAG_ARRAY {
                    if let Some(HeapObject::Array(arr)) =
                        self.heap.get_mut(arr_reg.as_id() as usize).and_then(|s| s.obj.as_mut())
                    {
                        arr.push(val);
                    }
                }
            }
            OP_LEN => {
                let target = self.reg(a1);
                let len = match target.tag {
                    TAG_ARRAY => match self.heap.get(target.as_id() as usize).and_then(|s| s.obj.as_ref()) {
                        Some(HeapObject::Array(arr)) => arr.len() as i32,
                        _ => 0,
                    },
                    TAG_TABLE => match self.heap.get(target.as_id() as usize).and_then(|s| s.obj.as_ref()) {
                        Some(HeapObject::Table(t)) => t.slots.len() as i32,
                        _ => 0,
                    },
                    TAG_STR => self.strings.get(target.as_id() as usize).map(|s| s.len() as i32).unwrap_or(0),
                    _ => 0,
                };
                self.set_reg(a0, SqReg::int(len));
            }
            OP_GC => {
                let reclaimed = self.run_gc();
                self.set_reg(a0, SqReg::int(reclaimed as i32));
            }
            _ => {
                self.ctx.halted = 1;
            }
        }
    }

    pub fn digest_state(&self) -> u64 {
        let mut buf = Vec::with_capacity(64);
        buf.extend_from_slice(&(self.last_return.tag as u64).to_le_bytes());
        buf.extend_from_slice(&self.last_return.payload.to_le_bytes());
        buf.extend_from_slice(&self.ctx.dispatch_count.to_le_bytes());
        buf.extend_from_slice(&self.ctx.tailcall_count.to_le_bytes());
        buf.extend_from_slice(&self.gc_cycles.to_le_bytes());
        buf.extend_from_slice(&self.gc_reclaimed.to_le_bytes());
        buf.extend_from_slice(&self.weak_nullified.to_le_bytes());
        buf.extend_from_slice(&self.yields.to_le_bytes());
        buf.extend_from_slice(&self.resumes.to_le_bytes());
        buf.extend_from_slice(&self.delegate_hits.to_le_bytes());
        buf.extend_from_slice(&self.metamethod_calls.to_le_bytes());
        xxh64(&buf, 0x5351_524C_564D_0003)
    }
}
