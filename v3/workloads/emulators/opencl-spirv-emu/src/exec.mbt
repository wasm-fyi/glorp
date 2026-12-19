/// Workgroup cooperative thread scheduler and SPIR-V SSA interpreter
/// with per-thread WasmGC SSA value frames and OpPhi predecessor tracking.

pub enum SsaVal {
  SUninit
  SBool(Bool)
  SInt(Int)
  SInt64(Int64)
  SFloat(Int) // 32-bit IEEE-754 bitpattern
  SVec(Array[Int])
  SPtr(SpirvPtr)
}

pub enum ThreadStatus {
  Running
  AtBarrier(Int, Int, Int)
  Finished
}

pub struct ThreadState {
  flat_local_id : Int
  local_id : (Int, Int, Int)
  wg_id : (Int, Int, Int)
  global_id : (Int, Int, Int)
  ssa : Array[SsaVal]
  func_slabs : Map[Int, MemorySlab]
  input_slabs : Map[Int, MemorySlab]
  mut cur_block_idx : Int
  mut prev_block_id : Int
  mut pc : Int
  mut status : ThreadStatus
  mut phis_resolved : Bool
}

pub struct ExecStats {
  mut ssa_instrs : Int64
  mut barriers_synced : Int
  mut mem_barriers : Int
  mut atomics_executed : Int
  mut phi_resolutions : Int
  mut branches_taken : Int
  mut mem_loads : Int
  mut mem_stores : Int
  mut workgroups_dispatched : Int
}

pub fn ExecStats::new() -> ExecStats {
  {
    ssa_instrs: 0L,
    barriers_synced: 0,
    mem_barriers: 0,
    atomics_executed: 0,
    phi_resolutions: 0,
    branches_taken: 0,
    mem_loads: 0,
    mem_stores: 0,
    workgroups_dispatched: 0,
  }
}

fn ssa_as_int(v : SsaVal) -> Int raise SpirvTrap {
  match v {
    SInt(n) => n
    SFloat(bits) => bits
    SBool(b) => if b { 1 } else { 0 }
    _ => raise TypeMismatch("expected integer SSA value")
  }
}

fn ssa_as_float_bits(v : SsaVal) -> Int raise SpirvTrap {
  match v {
    SFloat(bits) => bits
    SInt(n) => n
    _ => raise TypeMismatch("expected float SSA value")
  }
}

fn ssa_as_float(v : SsaVal) -> Float raise SpirvTrap {
  Float::reinterpret_from_int(ssa_as_float_bits(v))
}

fn ssa_as_bool(v : SsaVal) -> Bool raise SpirvTrap {
  match v {
    SBool(b) => b
    SInt(n) => n != 0
    _ => raise TypeMismatch("expected bool SSA value")
  }
}

fn ssa_as_ptr(v : SsaVal) -> SpirvPtr raise SpirvTrap {
  match v {
    SPtr(p) => p
    _ => raise TypeMismatch("expected pointer SSA value")
  }
}

fn get_ssa(th : ThreadState, id : Int) -> SsaVal raise SpirvTrap {
  if id < 0 || id >= th.ssa.length() {
    raise MissingSsaValue(id)
  }
  match th.ssa[id] {
    SUninit => raise MissingSsaValue(id)
    v => v
  }
}

fn set_ssa(th : ThreadState, id : Int, v : SsaVal) -> Unit raise SpirvTrap {
  if id < 0 || id >= th.ssa.length() {
    raise MissingSsaValue(id)
  }
  th.ssa[id] = v
}

fn make_scalar_val(
  mod : SpirvModule,
  ty_id : Int,
  raw_word : Int,
) -> SsaVal {
  match mod.types.get(ty_id) {
    Some(TyBool) => SBool(raw_word != 0)
    Some(TyFloat(_)) => SFloat(raw_word)
    _ => SInt(raw_word)
  }
}

fn init_thread_state(
  mod : SpirvModule,
  entry_fn : SpirvFunction,
  flat_local_id : Int,
  local_id : (Int, Int, Int),
  wg_id : (Int, Int, Int),
  local_size : (Int, Int, Int),
  num_wgs : (Int, Int, Int),
) -> ThreadState {
  let (lx, ly, lz) = local_id
  let (wx, wy, wz) = wg_id
  let (lsx, lsy, lsz) = local_size
  let (nwx, nwy, nwz) = num_wgs
  let gx = wx * lsx + lx
  let gy = wy * lsy + ly
  let gz = wz * lsz + lz

  let ssa : Array[SsaVal] = Array::make(mod.bound, SUninit)
  let func_slabs : Map[Int, MemorySlab] = Map([])
  let input_slabs : Map[Int, MemorySlab] = Map([])

  // Populate constants into SSA frame
  mod.consts.each(fn(cid, c) {
    match c {
      ConstBool(b) => ssa[cid] = SBool(b)
      ConstInt(n) => ssa[cid] = SInt(n)
      ConstInt64(n) => ssa[cid] = SInt64(n)
      ConstFloat(bits) => ssa[cid] = SFloat(bits)
      ConstComposite(_, elems) => {
        let words : Array[Int] = []
        for i = 0; i < elems.length(); i = i + 1 {
          let w = match ssa[elems[i]] {
            SInt(n) => n
            SFloat(bits) => bits
            SBool(b) => if b { 1 } else { 0 }
            _ => 0
          }
          words.push(w)
        }
        ssa[cid] = SVec(words)
      }
    }
  })

  // Populate global/workgroup/input variables
  for i = 0; i < mod.global_var_ids.length(); i = i + 1 {
    let vid = mod.global_var_ids[i]
    let sv = mod.vars.get(vid).unwrap()
    if sv.storage_class == SC_INPUT {
      let words = if sv.builtin == BUILTIN_LOCAL_INVOCATION_ID {
        [lx, ly, lz]
      } else if sv.builtin == BUILTIN_WORKGROUP_ID {
        [wx, wy, wz]
      } else if sv.builtin == BUILTIN_GLOBAL_INVOCATION_ID {
        [gx, gy, gz]
      } else if sv.builtin == BUILTIN_WORKGROUP_SIZE {
        [lsx, lsy, lsz]
      } else if sv.builtin == BUILTIN_NUM_WORKGROUPS {
        [nwx, nwy, nwz]
      } else if sv.builtin == BUILTIN_LOCAL_INVOCATION_INDEX {
        [flat_local_id]
      } else {
        let sz = mod.type_words.get(sv.pointee_type).unwrap_or(1)
        Array::make(sz, 0)
      }
      input_slabs.set(vid, MemorySlab::from_words(words, true, "input"))
    }
    ssa[vid] = SPtr(SpirvPtr::new(sv.storage_class, vid, 0, sv.pointee_type))
  }

  // Allocate per-thread Function storage-class slabs
  for i = 0; i < entry_fn.local_vars.length(); i = i + 1 {
    let lv = entry_fn.local_vars[i]
    let sz = mod.type_words.get(lv.pointee_type).unwrap_or(1)
    let slab = MemorySlab::new(sz, false, "func_local")
    func_slabs.set(lv.id, slab)
    ssa[lv.id] = SPtr(SpirvPtr::new(lv.storage_class, lv.id, 0, lv.pointee_type))
  }

  {
    flat_local_id,
    local_id,
    wg_id,
    global_id: (gx, gy, gz),
    ssa,
    func_slabs,
    input_slabs,
    cur_block_idx: 0,
    prev_block_id: -1,
    pc: 0,
    status: Running,
    phis_resolved: false,
  }
}

fn resolve_block_phis(
  blk : BasicBlock,
  th : ThreadState,
  stats : ExecStats,
) -> Unit raise SpirvTrap {
  if th.phis_resolved {
    return
  }
  let n = blk.phis.length()
  if n > 0 {
    let resolved : Array[(Int, SsaVal)] = []
    for i = 0; i < n; i = i + 1 {
      let phi = blk.phis[i]
      let ops = phi.operands
      let mut found = false
      let mut j = 0
      while j + 1 < ops.length() {
        let val_id = ops[j]
        let pred_id = ops[j + 1]
        if pred_id == th.prev_block_id {
          resolved.push((phi.result_id, get_ssa(th, val_id)))
          found = true
          break
        }
        j = j + 2
      }
      if !found {
        raise DecodeError(
          "OpPhi missing predecessor " + th.prev_block_id.to_string(),
        )
      }
    }
    for i = 0; i < resolved.length(); i = i + 1 {
      let (rid, val) = resolved[i]
      set_ssa(th, rid, val)
    }
    stats.phi_resolutions = stats.phi_resolutions + n
  }
  th.phis_resolved = true
}

fn compute_access_chain(
  mod : SpirvModule,
  th : ThreadState,
  operands : Array[Int],
) -> SpirvPtr raise SpirvTrap {
  let base_ptr = ssa_as_ptr(get_ssa(th, operands[0]))
  let mut cur_pointee = base_ptr.pointee_type
  let mut offset = base_ptr.word_offset

  for i = 1; i < operands.length(); i = i + 1 {
    let idx_val = ssa_as_int(get_ssa(th, operands[i]))
    let cur_ty = match mod.types.get(cur_pointee) {
      Some(t) => t
      None => raise InvalidPointer("missing pointee type " + cur_pointee.to_string())
    }
    match cur_ty {
      TyStruct(members) => {
        if idx_val < 0 || idx_val >= members.length() {
          raise OutOfBounds("struct member index out of bounds")
        }
        let mut member_off = 0
        for m = 0; m < idx_val; m = m + 1 {
          member_off = member_off + mod.type_words.get(members[m]).unwrap_or(1)
        }
        offset = offset + member_off
        cur_pointee = members[idx_val]
      }
      TyArray(elem, _) | TyRuntimeArray(elem) | TyVector(elem, _) => {
        let stride = mod.type_words.get(elem).unwrap_or(1)
        offset = offset + idx_val * stride
        cur_pointee = elem
      }
      _ => raise InvalidPointer("OpAccessChain into non-composite type")
    }
  }
  SpirvPtr::new(base_ptr.storage_class, base_ptr.slab_id, offset, cur_pointee)
}

fn step_thread_quantum(
  mod : SpirvModule,
  entry_fn : SpirvFunction,
  mem : MemoryContext,
  th : ThreadState,
  stats : ExecStats,
  quantum : Int,
) -> Unit raise SpirvTrap {
  let mut steps = 0
  while steps < quantum {
    match th.status {
      Running => ()
      _ => return
    }
    let blk = entry_fn.blocks[th.cur_block_idx]
    if !th.phis_resolved {
      resolve_block_phis(blk, th, stats)
    }
    if th.pc >= blk.instrs.length() {
      raise DecodeError("block ended without terminator")
    }
    let instr = blk.instrs[th.pc]
    let op = instr.opcode
    let ops = instr.operands
    stats.ssa_instrs = stats.ssa_instrs + 1L
    steps = steps + 1

    if op == OP_CONTROL_BARRIER {
      th.pc = th.pc + 1
      let exec_scope = ssa_as_int(get_ssa(th, ops[0]))
      let mem_scope = ssa_as_int(get_ssa(th, ops[1]))
      let mem_sem = ssa_as_int(get_ssa(th, ops[2]))
      th.status = AtBarrier(exec_scope, mem_scope, mem_sem)
      return
    } else if op == OP_MEMORY_BARRIER {
      stats.mem_barriers = stats.mem_barriers + 1
      th.pc = th.pc + 1
    } else if op == OP_RETURN || op == OP_RETURN_VALUE {
      th.status = Finished
      return
    } else if op == OP_UNREACHABLE {
      raise UnreachableExecuted
    } else if op == OP_BRANCH {
      let target_label = ops[0]
      let target_idx = match entry_fn.block_map.get(target_label) {
        Some(idx) => idx
        None => raise DecodeError("missing branch target label " + target_label.to_string())
      }
      th.prev_block_id = blk.label_id
      th.cur_block_idx = target_idx
      th.pc = 0
      th.phis_resolved = false
      stats.branches_taken = stats.branches_taken + 1
    } else if op == OP_BRANCH_CONDITIONAL {
      let cond = ssa_as_bool(get_ssa(th, ops[0]))
      let target_label = if cond { ops[1] } else { ops[2] }
      let target_idx = match entry_fn.block_map.get(target_label) {
        Some(idx) => idx
        None => raise DecodeError("missing conditional branch target " + target_label.to_string())
      }
      th.prev_block_id = blk.label_id
      th.cur_block_idx = target_idx
      th.pc = 0
      th.phis_resolved = false
      stats.branches_taken = stats.branches_taken + 1
    } else {
      // Non-control-flow instruction
      th.pc = th.pc + 1
      if op == OP_ACCESS_CHAIN || op == OP_IN_BOUNDS_ACCESS_CHAIN {
        let ptr = compute_access_chain(mod, th, ops)
        set_ssa(th, instr.result_id, SPtr(ptr))
      } else if op == OP_LOAD {
        let ptr = ssa_as_ptr(get_ssa(th, ops[0]))
        let ty = mod.types.get(instr.result_type)
        match ty {
          Some(TyVector(_, cnt)) => {
            let words : Array[Int] = []
            for k = 0; k < cnt; k = k + 1 {
              let p_k = ptr.offset(k, instr.result_type)
              words.push(mem.load_word(p_k, th.func_slabs, th.input_slabs))
            }
            stats.mem_loads = stats.mem_loads + cnt
            set_ssa(th, instr.result_id, SVec(words))
          }
          _ => {
            let w = mem.load_word(ptr, th.func_slabs, th.input_slabs)
            stats.mem_loads = stats.mem_loads + 1
            set_ssa(th, instr.result_id, make_scalar_val(mod, instr.result_type, w))
          }
        }
      } else if op == OP_STORE {
        let ptr = ssa_as_ptr(get_ssa(th, ops[0]))
        let val = get_ssa(th, ops[1])
        match val {
          SVec(words) => {
            for k = 0; k < words.length(); k = k + 1 {
              mem.store_word(
                ptr.offset(k, ptr.pointee_type),
                words[k],
                th.func_slabs,
                th.input_slabs,
              )
            }
            stats.mem_stores = stats.mem_stores + words.length()
          }
          _ => {
            let w = ssa_as_int(val)
            mem.store_word(ptr, w, th.func_slabs, th.input_slabs)
            stats.mem_stores = stats.mem_stores + 1
          }
        }
      } else if op == OP_COMPOSITE_EXTRACT {
        let vec = get_ssa(th, ops[0])
        let idx = ops[1]
        match vec {
          SVec(words) => {
            if idx < 0 || idx >= words.length() {
              raise OutOfBounds("OpCompositeExtract index out of bounds")
            }
            set_ssa(
              th,
              instr.result_id,
              make_scalar_val(mod, instr.result_type, words[idx]),
            )
          }
          _ => raise TypeMismatch("OpCompositeExtract on non-composite")
        }
      } else if op == OP_VECTOR_EXTRACT_DYNAMIC {
        let vec = get_ssa(th, ops[0])
        let idx = ssa_as_int(get_ssa(th, ops[1]))
        match vec {
          SVec(words) => {
            if idx < 0 || idx >= words.length() {
              raise OutOfBounds("OpVectorExtractDynamic index out of bounds")
            }
            set_ssa(
              th,
              instr.result_id,
              make_scalar_val(mod, instr.result_type, words[idx]),
            )
          }
          _ => raise TypeMismatch("OpVectorExtractDynamic on non-vector")
        }
      } else if op == OP_COMPOSITE_CONSTRUCT {
        let words : Array[Int] = []
        for k = 0; k < ops.length(); k = k + 1 {
          words.push(ssa_as_int(get_ssa(th, ops[k])))
        }
        set_ssa(th, instr.result_id, SVec(words))
      } else if op == OP_ATOMIC_I_ADD {
        let ptr = ssa_as_ptr(get_ssa(th, ops[0]))
        let delta = ssa_as_int(get_ssa(th, ops[3]))
        let old = mem.atomic_iadd(ptr, delta, th.func_slabs, th.input_slabs)
        stats.atomics_executed = stats.atomics_executed + 1
        set_ssa(th, instr.result_id, SInt(old))
      } else if op == OP_ATOMIC_EXCHANGE {
        let ptr = ssa_as_ptr(get_ssa(th, ops[0]))
        let val = ssa_as_int(get_ssa(th, ops[3]))
        let old = mem.atomic_exchange(ptr, val, th.func_slabs, th.input_slabs)
        stats.atomics_executed = stats.atomics_executed + 1
        set_ssa(th, instr.result_id, SInt(old))
      } else if op == OP_ATOMIC_U_MIN {
        let ptr = ssa_as_ptr(get_ssa(th, ops[0]))
        let val = ssa_as_int(get_ssa(th, ops[3]))
        let old = mem.atomic_umin(ptr, val, th.func_slabs, th.input_slabs)
        stats.atomics_executed = stats.atomics_executed + 1
        set_ssa(th, instr.result_id, SInt(old))
      } else if op == OP_ATOMIC_U_MAX {
        let ptr = ssa_as_ptr(get_ssa(th, ops[0]))
        let val = ssa_as_int(get_ssa(th, ops[3]))
        let old = mem.atomic_umax(ptr, val, th.func_slabs, th.input_slabs)
        stats.atomics_executed = stats.atomics_executed + 1
        set_ssa(th, instr.result_id, SInt(old))
      } else if op == OP_I_ADD {
        let a = ssa_as_int(get_ssa(th, ops[0]))
        let b = ssa_as_int(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SInt(a + b))
      } else if op == OP_I_SUB {
        let a = ssa_as_int(get_ssa(th, ops[0]))
        let b = ssa_as_int(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SInt(a - b))
      } else if op == OP_I_MUL {
        let a = ssa_as_int(get_ssa(th, ops[0]))
        let b = ssa_as_int(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SInt(a * b))
      } else if op == OP_S_DIV {
        let a = ssa_as_int(get_ssa(th, ops[0]))
        let b = ssa_as_int(get_ssa(th, ops[1]))
        if b == 0 { raise DivisionByZero }
        set_ssa(th, instr.result_id, SInt(a / b))
      } else if op == OP_U_DIV {
        let a = ssa_as_int(get_ssa(th, ops[0])).reinterpret_as_uint()
        let b = ssa_as_int(get_ssa(th, ops[1])).reinterpret_as_uint()
        if b == 0U { raise DivisionByZero }
        set_ssa(th, instr.result_id, SInt((a / b).reinterpret_as_int()))
      } else if op == OP_U_MOD {
        let a = ssa_as_int(get_ssa(th, ops[0])).reinterpret_as_uint()
        let b = ssa_as_int(get_ssa(th, ops[1])).reinterpret_as_uint()
        if b == 0U { raise DivisionByZero }
        set_ssa(th, instr.result_id, SInt((a % b).reinterpret_as_int()))
      } else if op == OP_S_REM {
        let a = ssa_as_int(get_ssa(th, ops[0]))
        let b = ssa_as_int(get_ssa(th, ops[1]))
        if b == 0 { raise DivisionByZero }
        set_ssa(th, instr.result_id, SInt(a % b))
      } else if op == OP_S_NEGATE {
        let a = ssa_as_int(get_ssa(th, ops[0]))
        set_ssa(th, instr.result_id, SInt(-a))
      } else if op == OP_F_ADD {
        let a = ssa_as_float(get_ssa(th, ops[0]))
        let b = ssa_as_float(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SFloat((a + b).reinterpret_as_int()))
      } else if op == OP_F_SUB {
        let a = ssa_as_float(get_ssa(th, ops[0]))
        let b = ssa_as_float(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SFloat((a - b).reinterpret_as_int()))
      } else if op == OP_F_MUL {
        let a = ssa_as_float(get_ssa(th, ops[0]))
        let b = ssa_as_float(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SFloat((a * b).reinterpret_as_int()))
      } else if op == OP_F_DIV {
        let a = ssa_as_float(get_ssa(th, ops[0]))
        let b = ssa_as_float(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SFloat((a / b).reinterpret_as_int()))
      } else if op == OP_F_NEGATE {
        let a = ssa_as_float(get_ssa(th, ops[0]))
        set_ssa(th, instr.result_id, SFloat((-a).reinterpret_as_int()))
      } else if op == OP_SHIFT_LEFT_LOGICAL {
        let a = ssa_as_int(get_ssa(th, ops[0]))
        let s = ssa_as_int(get_ssa(th, ops[1])) & 31
        set_ssa(th, instr.result_id, SInt(a << s))
      } else if op == OP_SHIFT_RIGHT_LOGICAL {
        let a = ssa_as_int(get_ssa(th, ops[0])).reinterpret_as_uint()
        let s = ssa_as_int(get_ssa(th, ops[1])) & 31
        set_ssa(th, instr.result_id, SInt((a >> s).reinterpret_as_int()))
      } else if op == OP_SHIFT_RIGHT_ARITHMETIC {
        let a = ssa_as_int(get_ssa(th, ops[0]))
        let s = ssa_as_int(get_ssa(th, ops[1])) & 31
        set_ssa(th, instr.result_id, SInt(a >> s))
      } else if op == OP_BITWISE_AND {
        let a = ssa_as_int(get_ssa(th, ops[0]))
        let b = ssa_as_int(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SInt(a & b))
      } else if op == OP_BITWISE_OR {
        let a = ssa_as_int(get_ssa(th, ops[0]))
        let b = ssa_as_int(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SInt(a | b))
      } else if op == OP_BITWISE_XOR {
        let a = ssa_as_int(get_ssa(th, ops[0]))
        let b = ssa_as_int(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SInt(a ^ b))
      } else if op == OP_NOT {
        let a = ssa_as_int(get_ssa(th, ops[0]))
        set_ssa(th, instr.result_id, SInt(a ^ -1))
      } else if op == OP_I_EQUAL {
        let a = ssa_as_int(get_ssa(th, ops[0]))
        let b = ssa_as_int(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SBool(a == b))
      } else if op == OP_I_NOT_EQUAL {
        let a = ssa_as_int(get_ssa(th, ops[0]))
        let b = ssa_as_int(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SBool(a != b))
      } else if op == OP_S_LESS_THAN {
        let a = ssa_as_int(get_ssa(th, ops[0]))
        let b = ssa_as_int(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SBool(a < b))
      } else if op == OP_S_LESS_THAN_EQUAL {
        let a = ssa_as_int(get_ssa(th, ops[0]))
        let b = ssa_as_int(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SBool(a <= b))
      } else if op == OP_S_GREATER_THAN {
        let a = ssa_as_int(get_ssa(th, ops[0]))
        let b = ssa_as_int(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SBool(a > b))
      } else if op == OP_S_GREATER_THAN_EQUAL {
        let a = ssa_as_int(get_ssa(th, ops[0]))
        let b = ssa_as_int(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SBool(a >= b))
      } else if op == OP_U_LESS_THAN {
        let a = ssa_as_int(get_ssa(th, ops[0])).reinterpret_as_uint()
        let b = ssa_as_int(get_ssa(th, ops[1])).reinterpret_as_uint()
        set_ssa(th, instr.result_id, SBool(a < b))
      } else if op == OP_U_LESS_THAN_EQUAL {
        let a = ssa_as_int(get_ssa(th, ops[0])).reinterpret_as_uint()
        let b = ssa_as_int(get_ssa(th, ops[1])).reinterpret_as_uint()
        set_ssa(th, instr.result_id, SBool(a <= b))
      } else if op == OP_U_GREATER_THAN {
        let a = ssa_as_int(get_ssa(th, ops[0])).reinterpret_as_uint()
        let b = ssa_as_int(get_ssa(th, ops[1])).reinterpret_as_uint()
        set_ssa(th, instr.result_id, SBool(a > b))
      } else if op == OP_U_GREATER_THAN_EQUAL {
        let a = ssa_as_int(get_ssa(th, ops[0])).reinterpret_as_uint()
        let b = ssa_as_int(get_ssa(th, ops[1])).reinterpret_as_uint()
        set_ssa(th, instr.result_id, SBool(a >= b))
      } else if op == OP_F_ORD_EQUAL {
        let a = ssa_as_float(get_ssa(th, ops[0]))
        let b = ssa_as_float(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SBool(a == b))
      } else if op == OP_F_ORD_NOT_EQUAL {
        let a = ssa_as_float(get_ssa(th, ops[0]))
        let b = ssa_as_float(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SBool(a != b))
      } else if op == OP_F_ORD_LESS_THAN {
        let a = ssa_as_float(get_ssa(th, ops[0]))
        let b = ssa_as_float(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SBool(a < b))
      } else if op == OP_F_ORD_GREATER_THAN {
        let a = ssa_as_float(get_ssa(th, ops[0]))
        let b = ssa_as_float(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SBool(a > b))
      } else if op == OP_F_ORD_LESS_THAN_EQUAL {
        let a = ssa_as_float(get_ssa(th, ops[0]))
        let b = ssa_as_float(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SBool(a <= b))
      } else if op == OP_F_ORD_GREATER_THAN_EQUAL {
        let a = ssa_as_float(get_ssa(th, ops[0]))
        let b = ssa_as_float(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SBool(a >= b))
      } else if op == OP_LOGICAL_EQUAL {
        let a = ssa_as_bool(get_ssa(th, ops[0]))
        let b = ssa_as_bool(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SBool(a == b))
      } else if op == OP_LOGICAL_NOT_EQUAL {
        let a = ssa_as_bool(get_ssa(th, ops[0]))
        let b = ssa_as_bool(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SBool(a != b))
      } else if op == OP_LOGICAL_OR {
        let a = ssa_as_bool(get_ssa(th, ops[0]))
        let b = ssa_as_bool(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SBool(a || b))
      } else if op == OP_LOGICAL_AND {
        let a = ssa_as_bool(get_ssa(th, ops[0]))
        let b = ssa_as_bool(get_ssa(th, ops[1]))
        set_ssa(th, instr.result_id, SBool(a && b))
      } else if op == OP_LOGICAL_NOT {
        let a = ssa_as_bool(get_ssa(th, ops[0]))
        set_ssa(th, instr.result_id, SBool(!a))
      } else if op == OP_SELECT {
        let cond = ssa_as_bool(get_ssa(th, ops[0]))
        let v = if cond { get_ssa(th, ops[1]) } else { get_ssa(th, ops[2]) }
        set_ssa(th, instr.result_id, v)
      } else if op == OP_CONVERT_S_TO_F {
        let a = ssa_as_int(get_ssa(th, ops[0]))
        let f = Float::from_int(a)
        set_ssa(th, instr.result_id, SFloat(f.reinterpret_as_int()))
      } else if op == OP_CONVERT_U_TO_F {
        let a = ssa_as_int(get_ssa(th, ops[0])).reinterpret_as_uint()
        let f = Float::from_uint(a)
        set_ssa(th, instr.result_id, SFloat(f.reinterpret_as_int()))
      } else if op == OP_CONVERT_F_TO_S {
        let f = ssa_as_float(get_ssa(th, ops[0]))
        set_ssa(th, instr.result_id, SInt(f.to_int()))
      } else if op == OP_CONVERT_F_TO_U {
        let f = ssa_as_float(get_ssa(th, ops[0]))
        set_ssa(th, instr.result_id, SInt(f.to_uint().reinterpret_as_int()))
      } else if op == OP_BITCAST {
        let v = ssa_as_int(get_ssa(th, ops[0]))
        set_ssa(th, instr.result_id, make_scalar_val(mod, instr.result_type, v))
      } else if op == OP_S_CONVERT || op == OP_U_CONVERT {
        let v = ssa_as_int(get_ssa(th, ops[0]))
        set_ssa(th, instr.result_id, SInt(v))
      } else {
        raise InvalidOpcode(op)
      }
    }
  }
}

pub fn dispatch_kernel(
  mod : SpirvModule,
  mem : MemoryContext,
  num_workgroups : (Int, Int, Int),
  stats : ExecStats,
) -> Unit raise SpirvTrap {
  let entry_fn = match mod.functions.get(mod.entry_func_id) {
    Some(f) => f
    None => raise DecodeError("missing entry point function")
  }
  if entry_fn.blocks.length() == 0 {
    raise DecodeError("entry function has no basic blocks")
  }

  // Bind variable IDs to bindings for Global/Uniform buffers
  for i = 0; i < mod.global_var_ids.length(); i = i + 1 {
    let vid = mod.global_var_ids[i]
    let sv = mod.vars.get(vid).unwrap()
    if sv.binding >= 0 {
      mem.map_var_binding(vid, sv.binding)
    }
  }

  let (lsx, lsy, lsz) = mod.local_size
  let (nwx, nwy, nwz) = num_workgroups
  let local_total = lsx * lsy * lsz

  for wz = 0; wz < nwz; wz = wz + 1 {
    for wy = 0; wy < nwy; wy = wy + 1 {
      for wx = 0; wx < nwx; wx = wx + 1 {
        stats.workgroups_dispatched = stats.workgroups_dispatched + 1
        // Isolate Workgroup shared-local memory per workgroup dispatch
        mem.clear_workgroup()
        for i = 0; i < mod.global_var_ids.length(); i = i + 1 {
          let vid = mod.global_var_ids[i]
          let sv = mod.vars.get(vid).unwrap()
          if sv.storage_class == SC_WORKGROUP {
            let words = mod.type_words.get(sv.pointee_type).unwrap_or(1)
            mem.alloc_workgroup_slab(vid, words, "wg_" + vid.to_string())
          }
        }

        // Spawn workgroup thread states
        let threads : Array[ThreadState] = []
        let mut flat = 0
        for lz = 0; lz < lsz; lz = lz + 1 {
          for ly = 0; ly < lsy; ly = ly + 1 {
            for lx = 0; lx < lsx; lx = lx + 1 {
              threads.push(
                init_thread_state(
                  mod,
                  entry_fn,
                  flat,
                  (lx, ly, lz),
                  (wx, wy, wz),
                  mod.local_size,
                  num_workgroups,
                ),
              )
              flat = flat + 1
            }
          }
        }

        // Cooperative scheduler loop: interleave thread quanta and synchronize barriers
        let mut wg_done = false
        while !wg_done {
          let mut any_running = false
          for t = 0; t < local_total; t = t + 1 {
            let th = threads[t]
            match th.status {
              Running => {
                step_thread_quantum(mod, entry_fn, mem, th, stats, 24)
                match th.status {
                  Running => any_running = true
                  _ => ()
                }
              }
              _ => ()
            }
          }

          if !any_running {
            let mut at_barrier = 0
            let mut finished = 0
            for t = 0; t < local_total; t = t + 1 {
              match threads[t].status {
                AtBarrier(_, _, _) => at_barrier = at_barrier + 1
                Finished => finished = finished + 1
                Running => ()
              }
            }
            if finished == local_total {
              wg_done = true
            } else if at_barrier == local_total {
              stats.barriers_synced = stats.barriers_synced + 1
              for t = 0; t < local_total; t = t + 1 {
                threads[t].status = Running
              }
            } else {
              raise BarrierDivergence(
                "workgroup barrier divergence: at_barrier=" +
                at_barrier.to_string() +
                " finished=" +
                finished.to_string(),
              )
            }
          }
        }
      }
    }
  }
}
