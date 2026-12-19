/// CLR Stack Execution Engine on WasmGC with Wasm 3.0 exception unwinding
/// (`suberror ClrThrow`) and explicit ECMA-335 try/catch/finally handler stack.

pub suberror ClrThrow {
  ClrThrow(ClrObj)
}

pub enum PendingUnwind {
  UnwindLeave(Int) // target_pc
  UnwindException(ClrObj)
}

pub struct ClrVm {
  meta : ClrMetadata
  verify_stats : VerifyStats
  mut instr_count : Int64
  mut calls_static : Int
  mut calls_virtual : Int
  mut calls_interface : Int
  mut boxes : Int
  mut unboxes : Int
  mut span_ops : Int
  mut span_slices : Int
  mut exceptions_thrown : Int
  mut exceptions_caught : Int
  mut finally_runs : Int
  mut rethrows : Int
  mut objects_allocated : Int
  mut arrays_allocated : Int
}

pub fn ClrVm::new(meta : ClrMetadata) -> ClrVm {
  {
    meta,
    verify_stats: VerifyStats::new(),
    instr_count: 0L,
    calls_static: 0,
    calls_virtual: 0,
    calls_interface: 0,
    boxes: 0,
    unboxes: 0,
    span_ops: 0,
    span_slices: 0,
    exceptions_thrown: 0,
    exceptions_caught: 0,
    finally_runs: 0,
    rethrows: 0,
    objects_allocated: 0,
    arrays_allocated: 0,
  }
}

fn as_i32(v : ClrVal) -> Int {
  match v {
    VInt32(n) => n
    VBool(b) => if b { 1 } else { 0 }
    _ => abort("expected i32")
  }
}

fn as_i64(v : ClrVal) -> Int64 {
  match v {
    VInt64(n) => n
    _ => abort("expected i64")
  }
}

fn val_is_truthy(v : ClrVal) -> Bool {
  match v {
    VInt32(n) => n != 0
    VBool(b) => b
    VRef(Some(_)) => true
    VRef(None) => false
    _ => false
  }
}

fn val_eq(a : ClrVal, b : ClrVal) -> Bool {
  match (a, b) {
    (VInt32(x), VInt32(y)) => x == y
    (VInt64(x), VInt64(y)) => x == y
    (VBool(x), VBool(y)) => x == y
    (VInt32(x), VBool(y)) => (x != 0) == y
    (VBool(x), VInt32(y)) => x == (y != 0)
    (VRef(None), VRef(None)) => true
    (VRef(Some(x)), VRef(Some(y))) => physical_equal(x, y)
    _ => false
  }
}

fn ClrVm::alloc_exception(self : ClrVm, name : String) -> ClrObj {
  self.objects_allocated = self.objects_allocated + 1
  let inst = self.meta.instantiate_type(TClass(name, []))
  let fields : Array[ClrVal] = []
  for i = 0; i < inst.instance_fields.length(); i = i + 1 {
    fields.push(default_val_for_type(self.meta, inst.instance_fields[i].concrete_type))
  }
  ObjInstance(inst, fields)
}

fn ClrVm::ensure_verified(self : ClrVm, im : InstantiatedMethod) -> Unit {
  if !im.verified {
    match verify_method(self.meta, im, self.verify_stats) {
      Ok(_) => ()
      Err(msg) => abort("CIL verification failed: " + msg)
    }
  }
}

fn ClrVm::box_type_inst(self : ClrVm, ty : ClrType) -> InstantiatedType {
  match ty {
    TInt32 => self.meta.instantiate_type(TValueType("System.Int32", []))
    TInt64 => self.meta.instantiate_type(TValueType("System.Int64", []))
    TBool => self.meta.instantiate_type(TValueType("System.Boolean", []))
    TValueType(_, _) => self.meta.instantiate_type(ty)
    _ => abort("cannot box non-value type: " + type_key(ty))
  }
}

fn obj_clr_type(obj : ClrObj) -> ClrType {
  match obj {
    ObjInstance(inst, _) => inst.ty
    ObjBoxed(inst, _) => inst.ty
    ObjInt32Array(_) => TArray(TInt32)
    ObjInt64Array(_) => TArray(TInt64)
    ObjValArray(et, _) => TArray(et)
  }
}

/// Find innermost EH clause matching `pc` (smallest try_end - try_start).
/// If `only_finally` is true, only considers EhFinally clauses not enclosing `exclude_target`.
fn find_innermost_eh(
  meta : ClrMetadata,
  clauses : Array[EhClause],
  pc : Int,
  only_finally : Bool,
  exclude_target : Int,
  ex_obj : ClrObj?,
) -> EhClause? {
  let mut best : EhClause? = None
  let mut best_span = 0x3FFFFFFF
  for i = 0; i < clauses.length(); i = i + 1 {
    let c = clauses[i]
    if pc >= c.try_start && pc < c.try_end {
      let span = c.try_end - c.try_start
      let eligible = match (c.kind, only_finally) {
        (EhFinally, true) => !(exclude_target >= c.try_start && exclude_target < c.try_end)
        (EhFinally, false) => true
        (EhCatch(cty), false) =>
          match ex_obj {
            Some(eo) => meta.is_assignable_to(obj_clr_type(eo), cty)
            None => false
          }
        (EhCatch(_), true) => false
      }
      if eligible && span < best_span {
        best = Some(c)
        best_span = span
      }
    }
  }
  best
}

pub fn ClrVm::exec_method(
  self : ClrVm,
  im : InstantiatedMethod,
  args : Array[ClrVal],
) -> ClrVal? raise ClrThrow {
  self.ensure_verified(im)

  let locals : Array[ClrVal] = []
  for i = 0; i < im.concrete_locals.length(); i = i + 1 {
    locals.push(default_val_for_type(self.meta, im.concrete_locals[i]))
  }

  let stack : Array[ClrVal] = []
  let unwind_stack : Array[PendingUnwind] = []
  let active_catch_ex : Array[ClrObj] = []
  let code = im.concrete_code
  let eh_clauses = im.concrete_eh
  let mut pc = 0
  let mut last_pc = 0

  while true {
    try {
      while pc < code.length() {
        last_pc = pc
        let op = code[pc]
        self.instr_count = self.instr_count + 1L

        match op {
          LdcI4(v) => {
            stack.push(VInt32(v))
            pc = pc + 1
          }
          LdcI8(v) => {
            stack.push(VInt64(v))
            pc = pc + 1
          }
          LdNull => {
            stack.push(VRef(None))
            pc = pc + 1
          }
          LdArg(idx) => {
            stack.push(args[idx])
            pc = pc + 1
          }
          LdLoc(idx) => {
            stack.push(locals[idx])
            pc = pc + 1
          }
          StLoc(idx) => {
            locals[idx] = stack.pop().unwrap()
            pc = pc + 1
          }
          Add => {
            let r = stack.pop().unwrap()
            let l = stack.pop().unwrap()
            match (l, r) {
              (VInt64(a), VInt64(b)) => stack.push(VInt64(a + b))
              _ => stack.push(VInt32(as_i32(l) + as_i32(r)))
            }
            pc = pc + 1
          }
          Sub => {
            let r = stack.pop().unwrap()
            let l = stack.pop().unwrap()
            match (l, r) {
              (VInt64(a), VInt64(b)) => stack.push(VInt64(a - b))
              _ => stack.push(VInt32(as_i32(l) - as_i32(r)))
            }
            pc = pc + 1
          }
          Mul => {
            let r = stack.pop().unwrap()
            let l = stack.pop().unwrap()
            match (l, r) {
              (VInt64(a), VInt64(b)) => stack.push(VInt64(a * b))
              _ => stack.push(VInt32(as_i32(l) * as_i32(r)))
            }
            pc = pc + 1
          }
          Div => {
            let r = stack.pop().unwrap()
            let l = stack.pop().unwrap()
            match (l, r) {
              (VInt64(a), VInt64(b)) => {
                if b == 0L {
                  self.exceptions_thrown = self.exceptions_thrown + 1
                  raise ClrThrow(self.alloc_exception("System.DivideByZeroException"))
                }
                stack.push(VInt64(a / b))
              }
              _ => {
                let b = as_i32(r)
                if b == 0 {
                  self.exceptions_thrown = self.exceptions_thrown + 1
                  raise ClrThrow(self.alloc_exception("System.DivideByZeroException"))
                }
                stack.push(VInt32(as_i32(l) / b))
              }
            }
            pc = pc + 1
          }
          Rem => {
            let r = stack.pop().unwrap()
            let l = stack.pop().unwrap()
            match (l, r) {
              (VInt64(a), VInt64(b)) => {
                if b == 0L {
                  self.exceptions_thrown = self.exceptions_thrown + 1
                  raise ClrThrow(self.alloc_exception("System.DivideByZeroException"))
                }
                stack.push(VInt64(a % b))
              }
              _ => {
                let b = as_i32(r)
                if b == 0 {
                  self.exceptions_thrown = self.exceptions_thrown + 1
                  raise ClrThrow(self.alloc_exception("System.DivideByZeroException"))
                }
                stack.push(VInt32(as_i32(l) % b))
              }
            }
            pc = pc + 1
          }
          And => {
            let r = stack.pop().unwrap()
            let l = stack.pop().unwrap()
            match (l, r) {
              (VInt64(a), VInt64(b)) => stack.push(VInt64(a & b))
              _ => stack.push(VInt32(as_i32(l) & as_i32(r)))
            }
            pc = pc + 1
          }
          Or => {
            let r = stack.pop().unwrap()
            let l = stack.pop().unwrap()
            match (l, r) {
              (VInt64(a), VInt64(b)) => stack.push(VInt64(a | b))
              _ => stack.push(VInt32(as_i32(l) | as_i32(r)))
            }
            pc = pc + 1
          }
          Xor => {
            let r = stack.pop().unwrap()
            let l = stack.pop().unwrap()
            match (l, r) {
              (VInt64(a), VInt64(b)) => stack.push(VInt64(a ^ b))
              _ => stack.push(VInt32(as_i32(l) ^ as_i32(r)))
            }
            pc = pc + 1
          }
          Shl => {
            let r = as_i32(stack.pop().unwrap())
            let l = stack.pop().unwrap()
            match l {
              VInt64(a) => stack.push(VInt64(a << (r & 63)))
              _ => stack.push(VInt32(as_i32(l) << (r & 31)))
            }
            pc = pc + 1
          }
          Shr => {
            let r = as_i32(stack.pop().unwrap())
            let l = stack.pop().unwrap()
            match l {
              VInt64(a) => stack.push(VInt64(a >> (r & 63)))
              _ => stack.push(VInt32(as_i32(l) >> (r & 31)))
            }
            pc = pc + 1
          }
          ConvI8 => {
            let v = stack.pop().unwrap()
            match v {
              VInt64(n) => stack.push(VInt64(n))
              _ => stack.push(VInt64(as_i32(v).to_int64()))
            }
            pc = pc + 1
          }
          Ceq => {
            let r = stack.pop().unwrap()
            let l = stack.pop().unwrap()
            stack.push(VInt32(if val_eq(l, r) { 1 } else { 0 }))
            pc = pc + 1
          }
          Clt => {
            let r = stack.pop().unwrap()
            let l = stack.pop().unwrap()
            let res = match (l, r) {
              (VInt64(a), VInt64(b)) => a < b
              _ => as_i32(l) < as_i32(r)
            }
            stack.push(VInt32(if res { 1 } else { 0 }))
            pc = pc + 1
          }
          Cgt => {
            let r = stack.pop().unwrap()
            let l = stack.pop().unwrap()
            let res = match (l, r) {
              (VInt64(a), VInt64(b)) => a > b
              _ => as_i32(l) > as_i32(r)
            }
            stack.push(VInt32(if res { 1 } else { 0 }))
            pc = pc + 1
          }
          Br(tgt) => pc = tgt
          BrFalse(tgt) => {
            let v = stack.pop().unwrap()
            pc = if !val_is_truthy(v) { tgt } else { pc + 1 }
          }
          BrTrue(tgt) => {
            let v = stack.pop().unwrap()
            pc = if val_is_truthy(v) { tgt } else { pc + 1 }
          }
          Blt(tgt) => {
            let r = stack.pop().unwrap()
            let l = stack.pop().unwrap()
            let cond = match (l, r) {
              (VInt64(a), VInt64(b)) => a < b
              _ => as_i32(l) < as_i32(r)
            }
            pc = if cond { tgt } else { pc + 1 }
          }
          Bgt(tgt) => {
            let r = stack.pop().unwrap()
            let l = stack.pop().unwrap()
            let cond = match (l, r) {
              (VInt64(a), VInt64(b)) => a > b
              _ => as_i32(l) > as_i32(r)
            }
            pc = if cond { tgt } else { pc + 1 }
          }
          Ret =>
            match im.concrete_ret {
              TVoid => return None
              _ => return Some(stack.pop().unwrap())
            }
          Dup => {
            stack.push(stack[stack.length() - 1])
            pc = pc + 1
          }
          Pop => {
            let _ = stack.pop()
            pc = pc + 1
          }
          NewObj(mr) => {
            let ctor = self.meta.resolve_method(mr)
            let n = ctor.concrete_params.length()
            let cargs : Array[ClrVal] = Array::make(n + 1, VInt32(0))
            let mut i = n
            while i >= 1 {
              cargs[i] = stack.pop().unwrap()
              i = i - 1
            }
            let inst = self.meta.instantiate_type(mr.owner)
            let fields : Array[ClrVal] = []
            for j = 0; j < inst.instance_fields.length(); j = j + 1 {
              fields.push(
                default_val_for_type(self.meta, inst.instance_fields[j].concrete_type),
              )
            }
            if inst.def.is_value_type {
              if inst.def.is_ref_struct {
                self.span_ops = self.span_ops + 1
              }
              let val = VStruct(inst, fields)
              cargs[0] = val
              let _ = self.exec_method(ctor, cargs)
              stack.push(val)
            } else {
              self.objects_allocated = self.objects_allocated + 1
              let obj = ObjInstance(inst, fields)
              cargs[0] = VRef(Some(obj))
              let _ = self.exec_method(ctor, cargs)
              stack.push(VRef(Some(obj)))
            }
            pc = pc + 1
          }
          Box(ty) => {
            let v = stack.pop().unwrap()
            let inst = self.box_type_inst(ty)
            self.objects_allocated = self.objects_allocated + 1
            self.boxes = self.boxes + 1
            stack.push(VRef(Some(ObjBoxed(inst, v))))
            pc = pc + 1
          }
          UnboxAny(ty) => {
            let v = stack.pop().unwrap()
            self.unboxes = self.unboxes + 1
            match v {
              VRef(Some(ObjBoxed(inst, inner))) => {
                if !self.meta.is_assignable_to(inst.ty, ty) {
                  self.exceptions_thrown = self.exceptions_thrown + 1
                  raise ClrThrow(self.alloc_exception("System.InvalidCastException"))
                }
                stack.push(inner)
              }
              VRef(Some(obj)) => {
                if !self.meta.is_assignable_to(obj_clr_type(obj), ty) {
                  self.exceptions_thrown = self.exceptions_thrown + 1
                  raise ClrThrow(self.alloc_exception("System.InvalidCastException"))
                }
                stack.push(v)
              }
              VRef(None) => {
                if self.meta.is_value_type(ty) {
                  self.exceptions_thrown = self.exceptions_thrown + 1
                  raise ClrThrow(self.alloc_exception("System.NullReferenceException"))
                }
                stack.push(VRef(None))
              }
              _ => {
                self.exceptions_thrown = self.exceptions_thrown + 1
                raise ClrThrow(self.alloc_exception("System.InvalidCastException"))
              }
            }
            pc = pc + 1
          }
          IsInst(ty) => {
            let v = stack.pop().unwrap()
            match v {
              VRef(Some(obj)) =>
                if self.meta.is_assignable_to(obj_clr_type(obj), ty) {
                  stack.push(v)
                } else {
                  stack.push(VRef(None))
                }
              _ => stack.push(VRef(None))
            }
            pc = pc + 1
          }
          LdFld(fr) => {
            let target = stack.pop().unwrap()
            let inst = self.meta.instantiate_type(fr.owner)
            let slot = inst.field_slot_map.get(fr.name).unwrap()
            match target {
              VStruct(_, fields) => {
                if inst.def.is_ref_struct {
                  self.span_ops = self.span_ops + 1
                }
                stack.push(fields[slot])
              }
              VRef(Some(ObjInstance(_, fields))) => stack.push(fields[slot])
              VRef(Some(ObjBoxed(_, VStruct(_, fields)))) => stack.push(fields[slot])
              VRef(None) => {
                self.exceptions_thrown = self.exceptions_thrown + 1
                raise ClrThrow(self.alloc_exception("System.NullReferenceException"))
              }
              _ => abort("invalid ldfld target")
            }
            pc = pc + 1
          }
          StFld(fr) => {
            let val = stack.pop().unwrap()
            let target = stack.pop().unwrap()
            let inst = self.meta.instantiate_type(fr.owner)
            let slot = inst.field_slot_map.get(fr.name).unwrap()
            match target {
              VStruct(_, fields) => fields[slot] = val
              VRef(Some(ObjInstance(_, fields))) => fields[slot] = val
              VRef(None) => {
                self.exceptions_thrown = self.exceptions_thrown + 1
                raise ClrThrow(self.alloc_exception("System.NullReferenceException"))
              }
              _ => abort("invalid stfld target")
            }
            pc = pc + 1
          }
          LdSFld(fr) => {
            let inst = self.meta.instantiate_type(fr.owner)
            let slot = inst.static_slot_map.get(fr.name).unwrap()
            stack.push(inst.static_fields[slot])
            pc = pc + 1
          }
          StSFld(fr) => {
            let val = stack.pop().unwrap()
            let inst = self.meta.instantiate_type(fr.owner)
            let slot = inst.static_slot_map.get(fr.name).unwrap()
            inst.static_fields[slot] = val
            pc = pc + 1
          }
          NewArr(elem_ty) => {
            let len = as_i32(stack.pop().unwrap())
            self.arrays_allocated = self.arrays_allocated + 1
            let obj = match elem_ty {
              TInt32 => ObjInt32Array(Array::make(len, 0))
              TInt64 => ObjInt64Array(Array::make(len, 0L))
              _ =>
                ObjValArray(
                  elem_ty,
                  Array::make(len, default_val_for_type(self.meta, elem_ty)),
                )
            }
            stack.push(VRef(Some(obj)))
            pc = pc + 1
          }
          LdLen => {
            let arr = stack.pop().unwrap()
            match arr {
              VRef(Some(ObjInt32Array(a))) => stack.push(VInt32(a.length()))
              VRef(Some(ObjInt64Array(a))) => stack.push(VInt32(a.length()))
              VRef(Some(ObjValArray(_, a))) => stack.push(VInt32(a.length()))
              VRef(None) => {
                self.exceptions_thrown = self.exceptions_thrown + 1
                raise ClrThrow(self.alloc_exception("System.NullReferenceException"))
              }
              _ => abort("invalid ldlen target")
            }
            pc = pc + 1
          }
          LdElem(_) => {
            let idx = as_i32(stack.pop().unwrap())
            let arr = stack.pop().unwrap()
            match arr {
              VRef(Some(ObjInt32Array(a))) => {
                if idx < 0 || idx >= a.length() {
                  self.exceptions_thrown = self.exceptions_thrown + 1
                  raise ClrThrow(self.alloc_exception("System.IndexOutOfRangeException"))
                }
                stack.push(VInt32(a[idx]))
              }
              VRef(Some(ObjInt64Array(a))) => {
                if idx < 0 || idx >= a.length() {
                  self.exceptions_thrown = self.exceptions_thrown + 1
                  raise ClrThrow(self.alloc_exception("System.IndexOutOfRangeException"))
                }
                stack.push(VInt64(a[idx]))
              }
              VRef(Some(ObjValArray(_, a))) => {
                if idx < 0 || idx >= a.length() {
                  self.exceptions_thrown = self.exceptions_thrown + 1
                  raise ClrThrow(self.alloc_exception("System.IndexOutOfRangeException"))
                }
                stack.push(a[idx])
              }
              VRef(None) => {
                self.exceptions_thrown = self.exceptions_thrown + 1
                raise ClrThrow(self.alloc_exception("System.NullReferenceException"))
              }
              _ => abort("invalid ldelem target")
            }
            pc = pc + 1
          }
          StElem(_) => {
            let val = stack.pop().unwrap()
            let idx = as_i32(stack.pop().unwrap())
            let arr = stack.pop().unwrap()
            match arr {
              VRef(Some(ObjInt32Array(a))) => {
                if idx < 0 || idx >= a.length() {
                  self.exceptions_thrown = self.exceptions_thrown + 1
                  raise ClrThrow(self.alloc_exception("System.IndexOutOfRangeException"))
                }
                a[idx] = as_i32(val)
              }
              VRef(Some(ObjInt64Array(a))) => {
                if idx < 0 || idx >= a.length() {
                  self.exceptions_thrown = self.exceptions_thrown + 1
                  raise ClrThrow(self.alloc_exception("System.IndexOutOfRangeException"))
                }
                a[idx] = as_i64(val)
              }
              VRef(Some(ObjValArray(_, a))) => {
                if idx < 0 || idx >= a.length() {
                  self.exceptions_thrown = self.exceptions_thrown + 1
                  raise ClrThrow(self.alloc_exception("System.IndexOutOfRangeException"))
                }
                a[idx] = val
              }
              VRef(None) => {
                self.exceptions_thrown = self.exceptions_thrown + 1
                raise ClrThrow(self.alloc_exception("System.NullReferenceException"))
              }
              _ => abort("invalid stelem target")
            }
            pc = pc + 1
          }
          Call(mr) => {
            let callee = self.meta.resolve_method(mr)
            let n = callee.concrete_params.length()
            let total = if callee.def.is_static { n } else { n + 1 }
            let cargs : Array[ClrVal] = Array::make(total, VInt32(0))
            let mut i = total - 1
            while i >= 0 {
              cargs[i] = stack.pop().unwrap()
              i = i - 1
            }
            self.calls_static = self.calls_static + 1
            if callee.def.name == "Slice" {
              self.span_slices = self.span_slices + 1
            }
            match self.exec_method(callee, cargs) {
              Some(ret) => stack.push(ret)
              None => ()
            }
            pc = pc + 1
          }
          CallVirt(mr) => {
            let declared = self.meta.resolve_method(mr)
            let n = declared.concrete_params.length()
            let total = n + 1
            let cargs : Array[ClrVal] = Array::make(total, VInt32(0))
            let mut i = total - 1
            while i >= 0 {
              cargs[i] = stack.pop().unwrap()
              i = i - 1
            }
            let recv_inst = match cargs[0] {
              VRef(Some(ObjInstance(inst, _))) => inst
              VRef(Some(ObjBoxed(inst, _))) => inst
              VRef(None) => {
                self.exceptions_thrown = self.exceptions_thrown + 1
                raise ClrThrow(self.alloc_exception("System.NullReferenceException"))
              }
              _ => abort("callvirt on non-object")
            }
            let owner_inst = self.meta.instantiate_type(mr.owner)
            let target = if owner_inst.def.is_interface {
              self.calls_interface = self.calls_interface + 1
              let itbl = recv_inst.itables.get(owner_inst.key).unwrap()
              itbl[declared.vtable_slot]
            } else if declared.vtable_slot >= 0 {
              self.calls_virtual = self.calls_virtual + 1
              recv_inst.vtable[declared.vtable_slot]
            } else {
              self.calls_virtual = self.calls_virtual + 1
              declared
            }
            match self.exec_method(target, cargs) {
              Some(ret) => stack.push(ret)
              None => ()
            }
            pc = pc + 1
          }
          Throw => {
            let ex = stack.pop().unwrap()
            match ex {
              VRef(Some(obj)) => {
                self.exceptions_thrown = self.exceptions_thrown + 1
                raise ClrThrow(obj)
              }
              VRef(None) => {
                self.exceptions_thrown = self.exceptions_thrown + 1
                raise ClrThrow(self.alloc_exception("System.NullReferenceException"))
              }
              _ => abort("throw non-object")
            }
          }
          Rethrow => {
            let ex = active_catch_ex.pop().unwrap()
            self.rethrows = self.rethrows + 1
            raise ClrThrow(ex)
          }
          Leave(target_pc) => {
            stack.clear()
            // Pop any active catch exception if leaving its catch handler
            for i = 0; i < eh_clauses.length(); i = i + 1 {
              let c = eh_clauses[i]
              match c.kind {
                EhCatch(_) =>
                  if pc >= c.handler_start &&
                    pc < c.handler_end &&
                    !(target_pc >= c.handler_start && target_pc < c.handler_end) {
                    if active_catch_ex.length() > 0 {
                      let _ = active_catch_ex.pop()
                    }
                  }
                _ => ()
              }
            }
            match find_innermost_eh(self.meta, eh_clauses, pc, true, target_pc, None) {
              Some(fin) => {
                self.finally_runs = self.finally_runs + 1
                unwind_stack.push(UnwindLeave(target_pc))
                pc = fin.handler_start
              }
              None => pc = target_pc
            }
          }
          EndFinally => {
            stack.clear()
            match unwind_stack.pop().unwrap() {
              UnwindLeave(target_pc) =>
                match find_innermost_eh(self.meta, eh_clauses, pc, true, target_pc, None) {
                  Some(outer_fin) => {
                    self.finally_runs = self.finally_runs + 1
                    unwind_stack.push(UnwindLeave(target_pc))
                    pc = outer_fin.handler_start
                  }
                  None => pc = target_pc
                }
              UnwindException(ex_obj) =>
                match find_innermost_eh(self.meta, eh_clauses, pc, false, -1, Some(ex_obj)) {
                  Some(outer_eh) =>
                    match outer_eh.kind {
                      EhCatch(_) => {
                        self.exceptions_caught = self.exceptions_caught + 1
                        stack.push(VRef(Some(ex_obj)))
                        active_catch_ex.push(ex_obj)
                        pc = outer_eh.handler_start
                      }
                      EhFinally => {
                        self.finally_runs = self.finally_runs + 1
                        unwind_stack.push(UnwindException(ex_obj))
                        pc = outer_eh.handler_start
                      }
                    }
                  None => raise ClrThrow(ex_obj)
                }
            }
          }
        }
      }
      return None
    } catch {
      ClrThrow(ex_obj) =>
        match find_innermost_eh(self.meta, eh_clauses, last_pc, false, -1, Some(ex_obj)) {
          Some(eh) => {
            stack.clear()
            match eh.kind {
              EhCatch(_) => {
                self.exceptions_caught = self.exceptions_caught + 1
                stack.push(VRef(Some(ex_obj)))
                active_catch_ex.push(ex_obj)
                pc = eh.handler_start
              }
              EhFinally => {
                self.finally_runs = self.finally_runs + 1
                unwind_stack.push(UnwindException(ex_obj))
                pc = eh.handler_start
              }
            }
          }
          None => raise ClrThrow(ex_obj)
        }
    }
  }
  None
}
