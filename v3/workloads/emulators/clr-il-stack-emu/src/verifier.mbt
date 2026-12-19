/// CIL Static Stack-Height & Type Verifier (ECMA-335 verification pass)

pub enum VerifyType {
  VTI4
  VTI8
  VTBool
  VTNull
  VTObj(ClrType)
  VTStruct(ClrType)
}

pub struct VerifyStats {
  mut verified_methods : Int
  mut verified_instructions : Int
  mut verified_branches : Int
  mut verified_eh_clauses : Int
}

pub fn VerifyStats::new() -> VerifyStats {
  {
    verified_methods: 0,
    verified_instructions: 0,
    verified_branches: 0,
    verified_eh_clauses: 0,
  }
}

fn clr_to_vtype(meta : ClrMetadata, ty : ClrType) -> VerifyType {
  match ty {
    TInt32 => VTI4
    TInt64 => VTI8
    TBool => VTBool
    TObject => VTObj(TObject)
    TArray(_) => VTObj(ty)
    TClass(_, _) => VTObj(ty)
    TValueType(_, _) => {
      let _ = meta.instantiate_type(ty)
      VTStruct(ty)
    }
    _ => VTObj(TObject)
  }
}

fn vtype_eq(a : VerifyType, b : VerifyType) -> Bool {
  match (a, b) {
    (VTI4, VTI4) | (VTI8, VTI8) | (VTBool, VTBool) | (VTNull, VTNull) => true
    (VTI4, VTBool) | (VTBool, VTI4) => true
    (VTObj(x), VTObj(y)) => type_key(x) == type_key(y)
    (VTStruct(x), VTStruct(y)) => type_key(x) == type_key(y)
    _ => false
  }
}

fn vtype_assignable(meta : ClrMetadata, vt : VerifyType, dst : ClrType) -> Bool {
  match (vt, dst) {
    (VTI4, TInt32) | (VTI4, TBool) | (VTBool, TBool) | (VTBool, TInt32) => true
    (VTI8, TInt64) => true
    (VTNull, TObject) | (VTNull, TClass(_, _)) | (VTNull, TArray(_)) => true
    (VTObj(src), _) => meta.is_assignable_to(src, dst)
    (VTStruct(src), TValueType(_, _)) => type_key(src) == type_key(dst)
    _ => false
  }
}

fn merge_vtype(
  meta : ClrMetadata,
  a : VerifyType,
  b : VerifyType,
) -> VerifyType? {
  if vtype_eq(a, b) {
    return Some(a)
  }
  match (a, b) {
    (VTNull, VTObj(t)) | (VTObj(t), VTNull) => Some(VTObj(t))
    (VTObj(x), VTObj(y)) =>
      if meta.is_assignable_to(x, y) {
        Some(VTObj(y))
      } else if meta.is_assignable_to(y, x) {
        Some(VTObj(x))
      } else {
        Some(VTObj(TObject))
      }
    _ => None
  }
}

fn merge_state(
  meta : ClrMetadata,
  states : Array[Array[VerifyType]?],
  worklist : Array[Int],
  pc : Int,
  incoming : Array[VerifyType],
) -> Result[Unit, String] {
  if pc < 0 || pc >= states.length() {
    return Err("branch target out of bounds: " + pc.to_string())
  }
  match states[pc] {
    None => {
      states[pc] = Some(incoming.copy())
      worklist.push(pc)
      Ok(())
    }
    Some(existing) => {
      if existing.length() != incoming.length() {
        return Err(
          "stack height mismatch at pc " +
          pc.to_string() +
          ": " +
          existing.length().to_string() +
          " vs " +
          incoming.length().to_string(),
        )
      }
      let mut changed = false
      for i = 0; i < existing.length(); i = i + 1 {
        match merge_vtype(meta, existing[i], incoming[i]) {
          Some(merged) =>
            if !vtype_eq(merged, existing[i]) {
              existing[i] = merged
              changed = true
            }
          None =>
            return Err("stack type mismatch at pc " + pc.to_string())
        }
      }
      if changed {
        worklist.push(pc)
      }
      Ok(())
    }
  }
}

fn pop_v(stk : Array[VerifyType], pc : Int) -> Result[VerifyType, String] {
  match stk.pop() {
    Some(v) => Ok(v)
    None => Err("stack underflow at pc " + pc.to_string())
  }
}

fn inside_eh_handler(
  clauses : Array[EhClause],
  pc : Int,
  want_catch : Bool,
) -> Bool {
  for i = 0; i < clauses.length(); i = i + 1 {
    let c = clauses[i]
    if pc >= c.handler_start && pc < c.handler_end {
      match (c.kind, want_catch) {
        (EhCatch(_), true) => return true
        (EhFinally, false) => return true
        _ => ()
      }
    }
  }
  false
}

pub fn verify_method(
  meta : ClrMetadata,
  m : InstantiatedMethod,
  stats : VerifyStats,
) -> Result[Unit, String] {
  if m.def.is_abstract {
    m.verified = true
    return Ok(())
  }
  let code = m.concrete_code
  if code.length() == 0 {
    return Err("empty non-abstract method: " + m.key)
  }

  let states : Array[Array[VerifyType]?] = Array::make(code.length(), None)
  let worklist : Array[Int] = []
  states[0] = Some([])
  worklist.push(0)

  // Seed EH handler entry states
  for i = 0; i < m.concrete_eh.length(); i = i + 1 {
    let eh = m.concrete_eh[i]
    if eh.try_start < 0 ||
      eh.try_end > code.length() ||
      eh.handler_start < 0 ||
      eh.handler_end > code.length() {
      return Err("invalid EH clause bounds in " + m.key)
    }
    let init_stk : Array[VerifyType] = match eh.kind {
      EhCatch(ty) => [VTObj(ty)]
      EhFinally => []
    }
    match merge_state(meta, states, worklist, eh.handler_start, init_stk) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    stats.verified_eh_clauses = stats.verified_eh_clauses + 1
  }

  while worklist.length() > 0 {
    let pc = worklist.pop().unwrap()
    let stk = states[pc].unwrap().copy()
    if stk.length() > m.def.max_stack {
      return Err("max_stack exceeded at pc " + pc.to_string() + " in " + m.key)
    }
    stats.verified_instructions = stats.verified_instructions + 1

    let op = code[pc]
    let mut fallthrough = true

    match op {
      LdcI4(_) => stk.push(VTI4)
      LdcI8(_) => stk.push(VTI8)
      LdNull => stk.push(VTNull)
      LdArg(idx) => {
        let arg_ty = if m.def.is_static {
          if idx < 0 || idx >= m.concrete_params.length() {
            return Err("ldarg out of range")
          }
          m.concrete_params[idx]
        } else if idx == 0 {
          m.owner_type
        } else {
          let pidx = idx - 1
          if pidx < 0 || pidx >= m.concrete_params.length() {
            return Err("ldarg out of range")
          }
          m.concrete_params[pidx]
        }
        stk.push(clr_to_vtype(meta, arg_ty))
      }
      LdLoc(idx) => {
        if idx < 0 || idx >= m.concrete_locals.length() {
          return Err("ldloc out of range")
        }
        stk.push(clr_to_vtype(meta, m.concrete_locals[idx]))
      }
      StLoc(idx) => {
        if idx < 0 || idx >= m.concrete_locals.length() {
          return Err("stloc out of range")
        }
        let v = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        if !vtype_assignable(meta, v, m.concrete_locals[idx]) {
          return Err("stloc type mismatch at pc " + pc.to_string())
        }
      }
      Add | Sub | Mul | Div | Rem | And | Or | Xor | Shl | Shr => {
        let r = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        let l = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        match (l, r) {
          (VTI4, VTI4) | (VTI4, VTBool) | (VTBool, VTI4) => stk.push(VTI4)
          (VTI8, VTI8) => stk.push(VTI8)
          _ => return Err("arithmetic type mismatch at pc " + pc.to_string())
        }
      }
      ConvI8 => {
        let v = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        match v {
          VTI4 | VTBool | VTI8 => stk.push(VTI8)
          _ => return Err("conv.i8 type mismatch")
        }
      }
      Ceq | Clt | Cgt => {
        let r = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        let l = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        if !vtype_eq(l, r) {
          match (l, r) {
            (VTObj(_), VTNull) | (VTNull, VTObj(_)) | (VTObj(_), VTObj(_)) => ()
            _ => return Err("cmp type mismatch at pc " + pc.to_string())
          }
        }
        stk.push(VTI4)
      }
      Br(tgt) => {
        fallthrough = false
        stats.verified_branches = stats.verified_branches + 1
        match merge_state(meta, states, worklist, tgt, stk) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
      }
      BrFalse(tgt) | BrTrue(tgt) => {
        let v = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        match v {
          VTI4 | VTBool | VTNull | VTObj(_) => ()
          _ => return Err("brfalse/brtrue invalid type")
        }
        stats.verified_branches = stats.verified_branches + 1
        match merge_state(meta, states, worklist, tgt, stk) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
      }
      Blt(tgt) | Bgt(tgt) => {
        let r = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        let l = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        match (l, r) {
          (VTI4, VTI4) | (VTI8, VTI8) => ()
          _ => return Err("blt/bgt type mismatch")
        }
        stats.verified_branches = stats.verified_branches + 1
        match merge_state(meta, states, worklist, tgt, stk) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
      }
      Ret => {
        fallthrough = false
        match m.concrete_ret {
          TVoid =>
            if stk.length() != 0 {
              return Err("non-empty stack at void ret in " + m.key)
            }
          ret_ty => {
            let v = match pop_v(stk, pc) {
              Ok(x) => x
              Err(e) => return Err(e)
            }
            if !vtype_assignable(meta, v, ret_ty) || stk.length() != 0 {
              return Err("ret value/stack mismatch in " + m.key)
            }
          }
        }
      }
      Dup => {
        if stk.length() == 0 {
          return Err("dup underflow")
        }
        stk.push(stk[stk.length() - 1])
      }
      Pop => {
        let _ = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
      }
      NewObj(mr) => {
        let ctor = meta.resolve_method(mr)
        let mut i = ctor.concrete_params.length() - 1
        while i >= 0 {
          let arg = match pop_v(stk, pc) {
            Ok(x) => x
            Err(e) => return Err(e)
          }
          if !vtype_assignable(meta, arg, ctor.concrete_params[i]) {
            return Err("newobj arg mismatch in " + m.key)
          }
          i = i - 1
        }
        stk.push(clr_to_vtype(meta, mr.owner))
      }
      Box(ty) => {
        if meta.is_ref_struct_type(ty) {
          return Err("CLR verifier violation: cannot box ref struct " + type_key(ty))
        }
        let v = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        if !vtype_assignable(meta, v, ty) {
          return Err("box source type mismatch")
        }
        stk.push(VTObj(TObject))
      }
      UnboxAny(ty) => {
        let v = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        match v {
          VTObj(_) | VTNull => stk.push(clr_to_vtype(meta, ty))
          _ => return Err("unbox.any requires object ref")
        }
      }
      IsInst(ty) => {
        let v = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        match v {
          VTObj(_) | VTNull => stk.push(VTObj(ty))
          _ => return Err("isinst requires object ref")
        }
      }
      LdFld(fr) => {
        let obj = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        let inst = meta.instantiate_type(fr.owner)
        let slot = match inst.field_slot_map.get(fr.name) {
          Some(s) => s
          None => return Err("missing field " + fr.name)
        }
        if !vtype_assignable(meta, obj, fr.owner) {
          return Err("ldfld target mismatch")
        }
        stk.push(clr_to_vtype(meta, inst.instance_fields[slot].concrete_type))
      }
      StFld(fr) => {
        let val = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        let obj = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        let inst = meta.instantiate_type(fr.owner)
        let slot = match inst.field_slot_map.get(fr.name) {
          Some(s) => s
          None => return Err("missing field " + fr.name)
        }
        let fty = inst.instance_fields[slot].concrete_type
        if meta.is_ref_struct_type(fty) && !inst.def.is_ref_struct {
          return Err("CLR verifier violation: ref struct field in non-ref-struct")
        }
        if !vtype_assignable(meta, obj, fr.owner) ||
          !vtype_assignable(meta, val, fty) {
          return Err("stfld type mismatch")
        }
      }
      LdSFld(fr) => {
        let inst = meta.instantiate_type(fr.owner)
        let slot = match inst.static_slot_map.get(fr.name) {
          Some(s) => s
          None => return Err("missing static field " + fr.name)
        }
        stk.push(clr_to_vtype(meta, inst.static_field_types[slot]))
      }
      StSFld(fr) => {
        let val = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        let inst = meta.instantiate_type(fr.owner)
        let slot = match inst.static_slot_map.get(fr.name) {
          Some(s) => s
          None => return Err("missing static field " + fr.name)
        }
        if meta.is_ref_struct_type(inst.static_field_types[slot]) {
          return Err("CLR verifier violation: static field cannot be ref struct")
        }
        if !vtype_assignable(meta, val, inst.static_field_types[slot]) {
          return Err("stsfld type mismatch")
        }
      }
      NewArr(elem_ty) => {
        if meta.is_ref_struct_type(elem_ty) {
          return Err("CLR verifier violation: cannot allocate array of ref struct")
        }
        let len = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        match len {
          VTI4 => stk.push(VTObj(TArray(elem_ty)))
          _ => return Err("newarr length must be i32")
        }
      }
      LdLen => {
        let arr = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        match arr {
          VTObj(TArray(_)) | VTNull => stk.push(VTI4)
          _ => return Err("ldlen requires array")
        }
      }
      LdElem(elem_ty) => {
        let idx = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        let arr = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        match (arr, idx) {
          (VTObj(TArray(_)), VTI4) | (VTNull, VTI4) =>
            stk.push(clr_to_vtype(meta, elem_ty))
          _ => return Err("ldelem type mismatch")
        }
      }
      StElem(elem_ty) => {
        let val = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        let idx = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        let arr = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        match (arr, idx) {
          (VTObj(TArray(_)), VTI4) | (VTNull, VTI4) =>
            if !vtype_assignable(meta, val, elem_ty) {
              return Err("stelem value type mismatch")
            }
          _ => return Err("stelem type mismatch")
        }
      }
      Call(mr) | CallVirt(mr) => {
        let callee = meta.resolve_method(mr)
        let mut i = callee.concrete_params.length() - 1
        while i >= 0 {
          let arg = match pop_v(stk, pc) {
            Ok(x) => x
            Err(e) => return Err(e)
          }
          if !vtype_assignable(meta, arg, callee.concrete_params[i]) {
            return Err("call arg mismatch in " + m.key + " calling " + callee.key)
          }
          i = i - 1
        }
        if !callee.def.is_static {
          let recv = match pop_v(stk, pc) {
            Ok(x) => x
            Err(e) => return Err(e)
          }
          if !vtype_assignable(meta, recv, mr.owner) {
            return Err("call receiver mismatch in " + m.key + " calling " + callee.key)
          }
        }
        match callee.concrete_ret {
          TVoid => ()
          rty => stk.push(clr_to_vtype(meta, rty))
        }
      }
      Throw => {
        fallthrough = false
        let ex = match pop_v(stk, pc) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        match ex {
          VTObj(_) | VTNull => ()
          _ => return Err("throw requires object ref")
        }
      }
      Rethrow => {
        fallthrough = false
        if !inside_eh_handler(m.concrete_eh, pc, true) {
          return Err("CLR verifier violation: rethrow outside catch handler")
        }
      }
      Leave(tgt) => {
        fallthrough = false
        stats.verified_branches = stats.verified_branches + 1
        match merge_state(meta, states, worklist, tgt, []) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
      }
      EndFinally => {
        fallthrough = false
        if !inside_eh_handler(m.concrete_eh, pc, false) {
          return Err("CLR verifier violation: endfinally outside finally handler")
        }
        if stk.length() != 0 {
          return Err("endfinally requires empty stack")
        }
      }
    }

    if fallthrough {
      if pc + 1 >= code.length() {
        return Err("control falls off end of method " + m.key)
      }
      match merge_state(meta, states, worklist, pc + 1, stk) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
    }
  }

  m.verified = true
  stats.verified_methods = stats.verified_methods + 1
  Ok(())
}
