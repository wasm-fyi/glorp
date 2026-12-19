/// Cleanroom SPIR-V 1.5 binary word-stream emitter assembling 3 GPU compute kernels:
///   1. Blelloch parallel exclusive prefix scan (Workgroup shared memory + barrier phases)
///   2. Tiled 8x8 shared-memory Float32 matrix multiplication (Uniform + Function + Workgroup)
///   3. Workgroup parallel histogram & tree reduction (OpAtomicIAdd + OpMemoryBarrier + OpControlBarrier)

priv struct SpirvBuilder {
  mut next_id : Int
  cap_words : Array[Int]
  mem_words : Array[Int]
  entry_words : Array[Int]
  mode_words : Array[Int]
  dec_words : Array[Int]
  type_words : Array[Int]
  func_words : Array[Int]
  int_consts : Map[Int, Int]
  float_consts : Map[Int, Int]
  mut ty_void_id : Int
  mut ty_bool_id : Int
  mut ty_i32_id : Int
  mut ty_u32_id : Int
  mut ty_f32_id : Int
  mut ty_uvec3_id : Int
}

fn SpirvBuilder::new() -> SpirvBuilder {
  {
    next_id: 1,
    cap_words: [],
    mem_words: [],
    entry_words: [],
    mode_words: [],
    dec_words: [],
    type_words: [],
    func_words: [],
    int_consts: {},
    float_consts: {},
    ty_void_id: -1,
    ty_bool_id: -1,
    ty_i32_id: -1,
    ty_u32_id: -1,
    ty_f32_id: -1,
    ty_uvec3_id: -1,
  }
}

fn SpirvBuilder::reserve_id(self : SpirvBuilder) -> Int {
  let id = self.next_id
  self.next_id = self.next_id + 1
  id
}

fn push_instr(buf : Array[Int], opcode : Int, args : Array[Int]) -> Unit {
  let wc = 1 + args.length()
  buf.push((wc << 16) | (opcode & 0xFFFF))
  for i = 0; i < args.length(); i = i + 1 {
    buf.push(args[i])
  }
}

fn encode_spirv_string(s : String) -> Array[Int] {
  let bytes : Array[Int] = []
  for i = 0; i < s.length(); i = i + 1 {
    bytes.push(s[i].to_int() & 0xFF)
  }
  bytes.push(0)
  while bytes.length() % 4 != 0 {
    bytes.push(0)
  }
  let words : Array[Int] = []
  let mut i = 0
  while i < bytes.length() {
    let w = bytes[i] |
      (bytes[i + 1] << 8) |
      (bytes[i + 2] << 16) |
      (bytes[i + 3] << 24)
    words.push(w)
    i = i + 4
  }
  words
}

fn SpirvBuilder::capability(self : SpirvBuilder, cap : Int) -> Unit {
  push_instr(self.cap_words, OP_CAPABILITY, [cap])
}

fn SpirvBuilder::memory_model(self : SpirvBuilder, addr : Int, mem : Int) -> Unit {
  push_instr(self.mem_words, OP_MEMORY_MODEL, [addr, mem])
}

fn SpirvBuilder::entry_point(
  self : SpirvBuilder,
  exec_model : Int,
  func_id : Int,
  name : String,
  interfaces : Array[Int],
) -> Unit {
  let args : Array[Int] = [exec_model, func_id]
  let sw = encode_spirv_string(name)
  for i = 0; i < sw.length(); i = i + 1 {
    args.push(sw[i])
  }
  for i = 0; i < interfaces.length(); i = i + 1 {
    args.push(interfaces[i])
  }
  push_instr(self.entry_words, OP_ENTRY_POINT, args)
}

fn SpirvBuilder::local_size(
  self : SpirvBuilder,
  func_id : Int,
  x : Int,
  y : Int,
  z : Int,
) -> Unit {
  push_instr(self.mode_words, OP_EXECUTION_MODE, [
    func_id, EXEC_MODE_LOCAL_SIZE, x, y, z,
  ])
}

fn SpirvBuilder::decorate(
  self : SpirvBuilder,
  target : Int,
  dec : Int,
  lits : Array[Int],
) -> Unit {
  let args : Array[Int] = [target, dec]
  for i = 0; i < lits.length(); i = i + 1 {
    args.push(lits[i])
  }
  push_instr(self.dec_words, OP_DECORATE, args)
}

fn SpirvBuilder::ty_void(self : SpirvBuilder) -> Int {
  if self.ty_void_id >= 0 {
    return self.ty_void_id
  }
  let id = self.reserve_id()
  push_instr(self.type_words, OP_TYPE_VOID, [id])
  self.ty_void_id = id
  id
}

fn SpirvBuilder::ty_bool(self : SpirvBuilder) -> Int {
  if self.ty_bool_id >= 0 {
    return self.ty_bool_id
  }
  let id = self.reserve_id()
  push_instr(self.type_words, OP_TYPE_BOOL, [id])
  self.ty_bool_id = id
  id
}

fn SpirvBuilder::ty_i32(self : SpirvBuilder) -> Int {
  if self.ty_i32_id >= 0 {
    return self.ty_i32_id
  }
  let id = self.reserve_id()
  push_instr(self.type_words, OP_TYPE_INT, [id, 32, 1])
  self.ty_i32_id = id
  id
}

fn SpirvBuilder::ty_u32(self : SpirvBuilder) -> Int {
  if self.ty_u32_id >= 0 {
    return self.ty_u32_id
  }
  let id = self.reserve_id()
  push_instr(self.type_words, OP_TYPE_INT, [id, 32, 0])
  self.ty_u32_id = id
  id
}

fn SpirvBuilder::ty_f32(self : SpirvBuilder) -> Int {
  if self.ty_f32_id >= 0 {
    return self.ty_f32_id
  }
  let id = self.reserve_id()
  push_instr(self.type_words, OP_TYPE_FLOAT, [id, 32])
  self.ty_f32_id = id
  id
}

fn SpirvBuilder::ty_uvec3(self : SpirvBuilder) -> Int {
  if self.ty_uvec3_id >= 0 {
    return self.ty_uvec3_id
  }
  let u32_id = self.ty_u32()
  let id = self.reserve_id()
  push_instr(self.type_words, OP_TYPE_VECTOR, [id, u32_id, 3])
  self.ty_uvec3_id = id
  id
}

fn SpirvBuilder::ty_array(self : SpirvBuilder, elem : Int, len_const_id : Int) -> Int {
  let id = self.reserve_id()
  push_instr(self.type_words, OP_TYPE_ARRAY, [id, elem, len_const_id])
  id
}

fn SpirvBuilder::ty_runtime_array(self : SpirvBuilder, elem : Int) -> Int {
  let id = self.reserve_id()
  push_instr(self.type_words, OP_TYPE_RUNTIME_ARRAY, [id, elem])
  id
}

fn SpirvBuilder::ty_struct(self : SpirvBuilder, members : Array[Int]) -> Int {
  let id = self.reserve_id()
  let args : Array[Int] = [id]
  for i = 0; i < members.length(); i = i + 1 {
    args.push(members[i])
  }
  push_instr(self.type_words, OP_TYPE_STRUCT, args)
  id
}

fn SpirvBuilder::ty_ptr(self : SpirvBuilder, sc : Int, pointee : Int) -> Int {
  let id = self.reserve_id()
  push_instr(self.type_words, OP_TYPE_POINTER, [id, sc, pointee])
  id
}

fn SpirvBuilder::ty_func(
  self : SpirvBuilder,
  ret : Int,
  params : Array[Int],
) -> Int {
  let id = self.reserve_id()
  let args : Array[Int] = [id, ret]
  for i = 0; i < params.length(); i = i + 1 {
    args.push(params[i])
  }
  push_instr(self.type_words, OP_TYPE_FUNCTION, args)
  id
}

fn SpirvBuilder::const_i32(self : SpirvBuilder, val : Int) -> Int {
  match self.int_consts.get(val) {
    Some(id) => id
    None => {
      let ty = self.ty_i32()
      let id = self.reserve_id()
      push_instr(self.type_words, OP_CONSTANT, [ty, id, val])
      self.int_consts.set(val, id)
      id
    }
  }
}

fn SpirvBuilder::const_f32_bits(self : SpirvBuilder, bits : Int) -> Int {
  match self.float_consts.get(bits) {
    Some(id) => id
    None => {
      let ty = self.ty_f32()
      let id = self.reserve_id()
      push_instr(self.type_words, OP_CONSTANT, [ty, id, bits])
      self.float_consts.set(bits, id)
      id
    }
  }
}

fn SpirvBuilder::global_var(self : SpirvBuilder, ptr_ty : Int, sc : Int) -> Int {
  let id = self.reserve_id()
  push_instr(self.type_words, OP_VARIABLE, [ptr_ty, id, sc])
  id
}

fn SpirvBuilder::func_var(self : SpirvBuilder, ptr_ty : Int) -> Int {
  let id = self.reserve_id()
  push_instr(self.func_words, OP_VARIABLE, [ptr_ty, id, SC_FUNCTION])
  id
}

fn SpirvBuilder::begin_func(self : SpirvBuilder, ret_ty : Int, func_ty : Int) -> Int {
  let id = self.reserve_id()
  push_instr(self.func_words, OP_FUNCTION, [ret_ty, id, 0, func_ty])
  id
}

fn SpirvBuilder::end_func(self : SpirvBuilder) -> Unit {
  push_instr(self.func_words, OP_FUNCTION_END, [])
}

fn SpirvBuilder::label(self : SpirvBuilder, id : Int) -> Unit {
  push_instr(self.func_words, OP_LABEL, [id])
}

fn SpirvBuilder::op(
  self : SpirvBuilder,
  opcode : Int,
  res_ty : Int,
  operands : Array[Int],
) -> Int {
  let id = self.reserve_id()
  self.op_with_id(id, opcode, res_ty, operands)
  id
}

fn SpirvBuilder::op_with_id(
  self : SpirvBuilder,
  res_id : Int,
  opcode : Int,
  res_ty : Int,
  operands : Array[Int],
) -> Unit {
  let args : Array[Int] = [res_ty, res_id]
  for i = 0; i < operands.length(); i = i + 1 {
    args.push(operands[i])
  }
  push_instr(self.func_words, opcode, args)
}

fn SpirvBuilder::void_op(
  self : SpirvBuilder,
  opcode : Int,
  operands : Array[Int],
) -> Unit {
  push_instr(self.func_words, opcode, operands)
}

fn SpirvBuilder::phi(
  self : SpirvBuilder,
  res_ty : Int,
  pairs : Array[(Int, Int)],
) -> Int {
  let ops : Array[Int] = []
  for i = 0; i < pairs.length(); i = i + 1 {
    let (v, b) = pairs[i]
    ops.push(v)
    ops.push(b)
  }
  self.op(OP_PHI, res_ty, ops)
}

fn SpirvBuilder::finish(self : SpirvBuilder) -> Array[Int] {
  let out : Array[Int] = [
    SPIRV_MAGIC,
    0x00010500, // SPIR-V 1.5
    0x00474C52, // Generator "GLR"
    self.next_id,
    0,
  ]
  let sections = [
    self.cap_words,
    self.mem_words,
    self.entry_words,
    self.mode_words,
    self.dec_words,
    self.type_words,
    self.func_words,
  ]
  for s = 0; s < sections.length(); s = s + 1 {
    let sec = sections[s]
    for i = 0; i < sec.length(); i = i + 1 {
      out.push(sec[i])
    }
  }
  out
}

/// Kernel 1: Blelloch parallel exclusive prefix scan (64 threads/WG, 128 elems/WG)
pub fn build_blelloch_scan_spirv() -> Array[Int] {
  let b = SpirvBuilder::new()
  b.capability(CAP_SHADER)
  b.memory_model(ADDR_LOGICAL, MEM_GLSL450)

  let t_void = b.ty_void()
  let t_bool = b.ty_bool()
  let t_i32 = b.ty_i32()
  let t_uvec3 = b.ty_uvec3()
  let t_fn = b.ty_func(t_void, [])

  let c_0 = b.const_i32(0)
  let c_1 = b.const_i32(1)
  let c_2 = b.const_i32(2)
  let c_64 = b.const_i32(64)
  let c_127 = b.const_i32(127)
  let c_128 = b.const_i32(128)
  let c_sem = b.const_i32(0x108)

  let t_ptr_in_uvec3 = b.ty_ptr(SC_INPUT, t_uvec3)
  let t_ptr_sb_i32 = b.ty_ptr(SC_STORAGE_BUFFER, t_i32)
  let t_ptr_wg_i32 = b.ty_ptr(SC_WORKGROUP, t_i32)
  let t_rt_arr = b.ty_runtime_array(t_i32)
  let t_sb_struct = b.ty_struct([t_rt_arr])
  let t_ptr_sb_struct = b.ty_ptr(SC_STORAGE_BUFFER, t_sb_struct)
  let t_arr128 = b.ty_array(t_i32, c_128)
  let t_ptr_wg_arr = b.ty_ptr(SC_WORKGROUP, t_arr128)

  let v_local_id = b.global_var(t_ptr_in_uvec3, SC_INPUT)
  let v_wg_id = b.global_var(t_ptr_in_uvec3, SC_INPUT)
  let v_in_buf = b.global_var(t_ptr_sb_struct, SC_STORAGE_BUFFER)
  let v_out_buf = b.global_var(t_ptr_sb_struct, SC_STORAGE_BUFFER)
  let v_block_sums = b.global_var(t_ptr_sb_struct, SC_STORAGE_BUFFER)
  let v_shared = b.global_var(t_ptr_wg_arr, SC_WORKGROUP)

  b.decorate(v_local_id, DEC_BUILTIN, [BUILTIN_LOCAL_INVOCATION_ID])
  b.decorate(v_wg_id, DEC_BUILTIN, [BUILTIN_WORKGROUP_ID])
  b.decorate(v_in_buf, DEC_DESCRIPTOR_SET, [0])
  b.decorate(v_in_buf, DEC_BINDING, [0])
  b.decorate(v_out_buf, DEC_DESCRIPTOR_SET, [0])
  b.decorate(v_out_buf, DEC_BINDING, [1])
  b.decorate(v_block_sums, DEC_DESCRIPTOR_SET, [0])
  b.decorate(v_block_sums, DEC_BINDING, [2])

  let fn_id = b.begin_func(t_void, t_fn)
  b.entry_point(EXEC_MODEL_GLCOMPUTE, fn_id, "blelloch_scan", [v_local_id, v_wg_id])
  b.local_size(fn_id, 64, 1, 1)

  let b_entry = b.reserve_id()
  let b_up_hdr = b.reserve_id()
  let b_up_body = b.reserve_id()
  let b_up_upd = b.reserve_id()
  let b_up_latch = b.reserve_id()
  let b_up_done = b.reserve_id()
  let b_clr_then = b.reserve_id()
  let b_clr_bar = b.reserve_id()
  let b_dn_hdr = b.reserve_id()
  let b_dn_body = b.reserve_id()
  let b_dn_upd = b.reserve_id()
  let b_dn_latch = b.reserve_id()
  let b_dn_done = b.reserve_id()

  let d_next_id = b.reserve_id()
  let s_next_id = b.reserve_id()
  let d2_next_id = b.reserve_id()
  let s2_next_id = b.reserve_id()

  // Entry
  b.label(b_entry)
  let lvec = b.op(OP_LOAD, t_uvec3, [v_local_id])
  let wvec = b.op(OP_LOAD, t_uvec3, [v_wg_id])
  let tid = b.op(OP_COMPOSITE_EXTRACT, t_i32, [lvec, 0])
  let wg = b.op(OP_COMPOSITE_EXTRACT, t_i32, [wvec, 0])
  let base = b.op(OP_I_MUL, t_i32, [wg, c_128])
  let tid64 = b.op(OP_I_ADD, t_i32, [tid, c_64])
  let g0 = b.op(OP_I_ADD, t_i32, [base, tid])
  let g1 = b.op(OP_I_ADD, t_i32, [base, tid64])

  let p_in0 = b.op(OP_ACCESS_CHAIN, t_ptr_sb_i32, [v_in_buf, c_0, g0])
  let p_in1 = b.op(OP_ACCESS_CHAIN, t_ptr_sb_i32, [v_in_buf, c_0, g1])
  let val0 = b.op(OP_LOAD, t_i32, [p_in0])
  let val1 = b.op(OP_LOAD, t_i32, [p_in1])
  let p_sh0 = b.op(OP_ACCESS_CHAIN, t_ptr_wg_i32, [v_shared, tid])
  let p_sh1 = b.op(OP_ACCESS_CHAIN, t_ptr_wg_i32, [v_shared, tid64])
  let two_tid = b.op(OP_I_MUL, t_i32, [tid, c_2])
  let t2p1 = b.op(OP_I_ADD, t_i32, [two_tid, c_1])
  let t2p2 = b.op(OP_I_ADD, t_i32, [two_tid, c_2])
  b.void_op(OP_STORE, [p_sh0, val0])
  b.void_op(OP_STORE, [p_sh1, val1])
  b.void_op(OP_CONTROL_BARRIER, [c_2, c_2, c_sem])
  b.void_op(OP_BRANCH, [b_up_hdr])

  // Up-sweep loop header
  b.label(b_up_hdr)
  let d = b.phi(t_i32, [(c_64, b_entry), (d_next_id, b_up_latch)])
  let stride = b.phi(t_i32, [(c_1, b_entry), (s_next_id, b_up_latch)])
  let up_cond = b.op(OP_S_GREATER_THAN, t_bool, [d, c_0])
  b.void_op(OP_BRANCH_CONDITIONAL, [up_cond, b_up_body, b_up_done])

  b.label(b_up_body)
  let up_act = b.op(OP_S_LESS_THAN, t_bool, [tid, d])
  b.void_op(OP_BRANCH_CONDITIONAL, [up_act, b_up_upd, b_up_latch])

  b.label(b_up_upd)
  let ai = b.op(OP_I_SUB, t_i32, [b.op(OP_I_MUL, t_i32, [stride, t2p1]), c_1])
  let bi = b.op(OP_I_SUB, t_i32, [b.op(OP_I_MUL, t_i32, [stride, t2p2]), c_1])
  let pa = b.op(OP_ACCESS_CHAIN, t_ptr_wg_i32, [v_shared, ai])
  let pb = b.op(OP_ACCESS_CHAIN, t_ptr_wg_i32, [v_shared, bi])
  let va = b.op(OP_LOAD, t_i32, [pa])
  let vb = b.op(OP_LOAD, t_i32, [pb])
  b.void_op(OP_STORE, [pb, b.op(OP_I_ADD, t_i32, [vb, va])])
  b.void_op(OP_BRANCH, [b_up_latch])

  b.label(b_up_latch)
  b.void_op(OP_CONTROL_BARRIER, [c_2, c_2, c_sem])
  b.op_with_id(d_next_id, OP_SHIFT_RIGHT_ARITHMETIC, t_i32, [d, c_1])
  b.op_with_id(s_next_id, OP_SHIFT_LEFT_LOGICAL, t_i32, [stride, c_1])
  b.void_op(OP_BRANCH, [b_up_hdr])

  // Clear last element & record block sum
  b.label(b_up_done)
  let is_z = b.op(OP_I_EQUAL, t_bool, [tid, c_0])
  b.void_op(OP_BRANCH_CONDITIONAL, [is_z, b_clr_then, b_clr_bar])

  b.label(b_clr_then)
  let p_last = b.op(OP_ACCESS_CHAIN, t_ptr_wg_i32, [v_shared, c_127])
  let wg_sum = b.op(OP_LOAD, t_i32, [p_last])
  let p_bs = b.op(OP_ACCESS_CHAIN, t_ptr_sb_i32, [v_block_sums, c_0, wg])
  b.void_op(OP_STORE, [p_bs, wg_sum])
  b.void_op(OP_STORE, [p_last, c_0])
  b.void_op(OP_BRANCH, [b_clr_bar])

  b.label(b_clr_bar)
  b.void_op(OP_CONTROL_BARRIER, [c_2, c_2, c_sem])
  b.void_op(OP_BRANCH, [b_dn_hdr])

  // Down-sweep loop
  b.label(b_dn_hdr)
  let d2 = b.phi(t_i32, [(c_1, b_clr_bar), (d2_next_id, b_dn_latch)])
  let stride2 = b.phi(t_i32, [(c_64, b_clr_bar), (s2_next_id, b_dn_latch)])
  let dn_cond = b.op(OP_S_LESS_THAN, t_bool, [d2, c_128])
  b.void_op(OP_BRANCH_CONDITIONAL, [dn_cond, b_dn_body, b_dn_done])

  b.label(b_dn_body)
  let dn_act = b.op(OP_S_LESS_THAN, t_bool, [tid, d2])
  b.void_op(OP_BRANCH_CONDITIONAL, [dn_act, b_dn_upd, b_dn_latch])

  b.label(b_dn_upd)
  let ai2 = b.op(OP_I_SUB, t_i32, [b.op(OP_I_MUL, t_i32, [stride2, t2p1]), c_1])
  let bi2 = b.op(OP_I_SUB, t_i32, [b.op(OP_I_MUL, t_i32, [stride2, t2p2]), c_1])
  let pa2 = b.op(OP_ACCESS_CHAIN, t_ptr_wg_i32, [v_shared, ai2])
  let pb2 = b.op(OP_ACCESS_CHAIN, t_ptr_wg_i32, [v_shared, bi2])
  let tval = b.op(OP_LOAD, t_i32, [pa2])
  let bval = b.op(OP_LOAD, t_i32, [pb2])
  b.void_op(OP_STORE, [pa2, bval])
  b.void_op(OP_STORE, [pb2, b.op(OP_I_ADD, t_i32, [bval, tval])])
  b.void_op(OP_BRANCH, [b_dn_latch])

  b.label(b_dn_latch)
  b.void_op(OP_CONTROL_BARRIER, [c_2, c_2, c_sem])
  b.op_with_id(d2_next_id, OP_SHIFT_LEFT_LOGICAL, t_i32, [d2, c_1])
  b.op_with_id(s2_next_id, OP_SHIFT_RIGHT_ARITHMETIC, t_i32, [stride2, c_1])
  b.void_op(OP_BRANCH, [b_dn_hdr])

  // Write results back to global memory
  b.label(b_dn_done)
  let out0 = b.op(OP_LOAD, t_i32, [p_sh0])
  let out1 = b.op(OP_LOAD, t_i32, [p_sh1])
  let p_out0 = b.op(OP_ACCESS_CHAIN, t_ptr_sb_i32, [v_out_buf, c_0, g0])
  let p_out1 = b.op(OP_ACCESS_CHAIN, t_ptr_sb_i32, [v_out_buf, c_0, g1])
  b.void_op(OP_STORE, [p_out0, out0])
  b.void_op(OP_STORE, [p_out1, out1])
  b.void_op(OP_RETURN, [])
  b.end_func()

  b.finish()
}

/// Kernel 2: Tiled 8x8 shared-memory Float32 matrix multiplication
pub fn build_tiled_matmul_spirv() -> Array[Int] {
  let b = SpirvBuilder::new()
  b.capability(CAP_SHADER)
  b.memory_model(ADDR_LOGICAL, MEM_GLSL450)

  let t_void = b.ty_void()
  let t_bool = b.ty_bool()
  let t_i32 = b.ty_i32()
  let t_f32 = b.ty_f32()
  let t_uvec3 = b.ty_uvec3()
  let t_fn = b.ty_func(t_void, [])

  let c_0 = b.const_i32(0)
  let c_1 = b.const_i32(1)
  let c_2 = b.const_i32(2)
  let c_3 = b.const_i32(3)
  let c_8 = b.const_i32(8)
  let c_64 = b.const_i32(64)
  let c_sem = b.const_i32(0x108)
  let c_fzero = b.const_f32_bits(0)

  let t_ptr_in_uvec3 = b.ty_ptr(SC_INPUT, t_uvec3)
  let t_ptr_uni_i32 = b.ty_ptr(SC_UNIFORM, t_i32)
  let t_ptr_sb_f32 = b.ty_ptr(SC_STORAGE_BUFFER, t_f32)
  let t_ptr_wg_f32 = b.ty_ptr(SC_WORKGROUP, t_f32)
  let t_ptr_fn_f32 = b.ty_ptr(SC_FUNCTION, t_f32)

  // Uniform dims struct: { M, N, K, num_tiles }
  let t_dims_struct = b.ty_struct([t_i32, t_i32, t_i32, t_i32])
  let t_ptr_uni_struct = b.ty_ptr(SC_UNIFORM, t_dims_struct)

  let t_rt_f32 = b.ty_runtime_array(t_f32)
  let t_sb_f32 = b.ty_struct([t_rt_f32])
  let t_ptr_sb_struct = b.ty_ptr(SC_STORAGE_BUFFER, t_sb_f32)

  let t_arr64 = b.ty_array(t_f32, c_64)
  let t_ptr_wg_arr = b.ty_ptr(SC_WORKGROUP, t_arr64)

  let v_local_id = b.global_var(t_ptr_in_uvec3, SC_INPUT)
  let v_global_id = b.global_var(t_ptr_in_uvec3, SC_INPUT)
  let v_dims = b.global_var(t_ptr_uni_struct, SC_UNIFORM)
  let v_mat_a = b.global_var(t_ptr_sb_struct, SC_STORAGE_BUFFER)
  let v_mat_b = b.global_var(t_ptr_sb_struct, SC_STORAGE_BUFFER)
  let v_mat_c = b.global_var(t_ptr_sb_struct, SC_STORAGE_BUFFER)
  let v_tile_a = b.global_var(t_ptr_wg_arr, SC_WORKGROUP)
  let v_tile_b = b.global_var(t_ptr_wg_arr, SC_WORKGROUP)

  b.decorate(v_local_id, DEC_BUILTIN, [BUILTIN_LOCAL_INVOCATION_ID])
  b.decorate(v_global_id, DEC_BUILTIN, [BUILTIN_GLOBAL_INVOCATION_ID])
  b.decorate(v_dims, DEC_DESCRIPTOR_SET, [0])
  b.decorate(v_dims, DEC_BINDING, [0])
  b.decorate(v_mat_a, DEC_DESCRIPTOR_SET, [0])
  b.decorate(v_mat_a, DEC_BINDING, [1])
  b.decorate(v_mat_b, DEC_DESCRIPTOR_SET, [0])
  b.decorate(v_mat_b, DEC_BINDING, [2])
  b.decorate(v_mat_c, DEC_DESCRIPTOR_SET, [0])
  b.decorate(v_mat_c, DEC_BINDING, [3])

  let fn_id = b.begin_func(t_void, t_fn)
  b.entry_point(EXEC_MODEL_GLCOMPUTE, fn_id, "tiled_matmul_f32", [
    v_local_id, v_global_id,
  ])
  b.local_size(fn_id, 8, 8, 1)

  let b_entry = b.reserve_id()
  let b_tile_hdr = b.reserve_id()
  let b_tile_load = b.reserve_id()
  let b_k_hdr = b.reserve_id()
  let b_k_body = b.reserve_id()
  let b_tile_latch = b.reserve_id()
  let b_done = b.reserve_id()

  let t_next_id = b.reserve_id()
  let k_next_id = b.reserve_id()

  b.label(b_entry)
  let acc_var = b.func_var(t_ptr_fn_f32)
  let lvec = b.op(OP_LOAD, t_uvec3, [v_local_id])
  let gvec = b.op(OP_LOAD, t_uvec3, [v_global_id])
  let lx = b.op(OP_COMPOSITE_EXTRACT, t_i32, [lvec, 0])
  let ly = b.op(OP_COMPOSITE_EXTRACT, t_i32, [lvec, 1])
  let col = b.op(OP_COMPOSITE_EXTRACT, t_i32, [gvec, 0])
  let row = b.op(OP_COMPOSITE_EXTRACT, t_i32, [gvec, 1])

  let u_n = b.op(OP_LOAD, t_i32, [b.op(OP_ACCESS_CHAIN, t_ptr_uni_i32, [v_dims, c_1])])
  let u_k = b.op(OP_LOAD, t_i32, [b.op(OP_ACCESS_CHAIN, t_ptr_uni_i32, [v_dims, c_2])])
  let u_num_tiles = b.op(OP_LOAD, t_i32, [b.op(OP_ACCESS_CHAIN, t_ptr_uni_i32, [v_dims, c_3])])

  let ly8 = b.op(OP_I_MUL, t_i32, [ly, c_8])
  let tile_idx = b.op(OP_I_ADD, t_i32, [ly8, lx])
  let p_ta_w = b.op(OP_ACCESS_CHAIN, t_ptr_wg_f32, [v_tile_a, tile_idx])
  let p_tb_w = b.op(OP_ACCESS_CHAIN, t_ptr_wg_f32, [v_tile_b, tile_idx])

  b.void_op(OP_STORE, [acc_var, c_fzero])
  b.void_op(OP_BRANCH, [b_tile_hdr])

  // Outer tile loop
  b.label(b_tile_hdr)
  let t = b.phi(t_i32, [(c_0, b_entry), (t_next_id, b_tile_latch)])
  let t_cond = b.op(OP_S_LESS_THAN, t_bool, [t, u_num_tiles])
  b.void_op(OP_BRANCH_CONDITIONAL, [t_cond, b_tile_load, b_done])

  b.label(b_tile_load)
  let t8 = b.op(OP_I_MUL, t_i32, [t, c_8])
  let a_col = b.op(OP_I_ADD, t_i32, [t8, lx])
  let a_idx = b.op(OP_I_ADD, t_i32, [b.op(OP_I_MUL, t_i32, [row, u_k]), a_col])
  let va_g = b.op(OP_LOAD, t_f32, [b.op(OP_ACCESS_CHAIN, t_ptr_sb_f32, [v_mat_a, c_0, a_idx])])
  b.void_op(OP_STORE, [p_ta_w, va_g])

  let b_row = b.op(OP_I_ADD, t_i32, [t8, ly])
  let b_idx = b.op(OP_I_ADD, t_i32, [b.op(OP_I_MUL, t_i32, [b_row, u_n]), col])
  let vb_g = b.op(OP_LOAD, t_f32, [b.op(OP_ACCESS_CHAIN, t_ptr_sb_f32, [v_mat_b, c_0, b_idx])])
  b.void_op(OP_STORE, [p_tb_w, vb_g])

  b.void_op(OP_CONTROL_BARRIER, [c_2, c_2, c_sem])
  b.void_op(OP_BRANCH, [b_k_hdr])

  // Inner k=0..8 dot product loop
  b.label(b_k_hdr)
  let k = b.phi(t_i32, [(c_0, b_tile_load), (k_next_id, b_k_body)])
  let k_cond = b.op(OP_S_LESS_THAN, t_bool, [k, c_8])
  b.void_op(OP_BRANCH_CONDITIONAL, [k_cond, b_k_body, b_tile_latch])

  b.label(b_k_body)
  let idx_a = b.op(OP_I_ADD, t_i32, [ly8, k])
  let idx_b = b.op(OP_I_ADD, t_i32, [b.op(OP_I_MUL, t_i32, [k, c_8]), lx])
  let ta = b.op(OP_LOAD, t_f32, [b.op(OP_ACCESS_CHAIN, t_ptr_wg_f32, [v_tile_a, idx_a])])
  let tb = b.op(OP_LOAD, t_f32, [b.op(OP_ACCESS_CHAIN, t_ptr_wg_f32, [v_tile_b, idx_b])])
  let prod = b.op(OP_F_MUL, t_f32, [ta, tb])
  let cur_acc = b.op(OP_LOAD, t_f32, [acc_var])
  let nxt_acc = b.op(OP_F_ADD, t_f32, [cur_acc, prod])
  b.void_op(OP_STORE, [acc_var, nxt_acc])
  b.op_with_id(k_next_id, OP_I_ADD, t_i32, [k, c_1])
  b.void_op(OP_BRANCH, [b_k_hdr])

  b.label(b_tile_latch)
  b.void_op(OP_CONTROL_BARRIER, [c_2, c_2, c_sem])
  b.op_with_id(t_next_id, OP_I_ADD, t_i32, [t, c_1])
  b.void_op(OP_BRANCH, [b_tile_hdr])

  b.label(b_done)
  let c_idx = b.op(OP_I_ADD, t_i32, [b.op(OP_I_MUL, t_i32, [row, u_n]), col])
  let final_acc = b.op(OP_LOAD, t_f32, [acc_var])
  b.void_op(OP_STORE, [b.op(OP_ACCESS_CHAIN, t_ptr_sb_f32, [v_mat_c, c_0, c_idx]), final_acc])
  b.void_op(OP_RETURN, [])
  b.end_func()

  b.finish()
}

/// Kernel 3: Workgroup parallel histogram & tree reduction (OpAtomicIAdd + barriers)
pub fn build_histogram_reduce_spirv() -> Array[Int] {
  let b = SpirvBuilder::new()
  b.capability(CAP_SHADER)
  b.memory_model(ADDR_LOGICAL, MEM_GLSL450)

  let t_void = b.ty_void()
  let t_bool = b.ty_bool()
  let t_i32 = b.ty_i32()
  let t_uvec3 = b.ty_uvec3()
  let t_fn = b.ty_func(t_void, [])

  let c_0 = b.const_i32(0)
  let c_1 = b.const_i32(1)
  let c_2 = b.const_i32(2)
  let c_4 = b.const_i32(4)
  let c_15 = b.const_i32(15)
  let c_16 = b.const_i32(16)
  let c_32 = b.const_i32(32)
  let c_64 = b.const_i32(64)
  let c_sem = b.const_i32(0x108)

  let t_ptr_in_uvec3 = b.ty_ptr(SC_INPUT, t_uvec3)
  let t_ptr_sb_i32 = b.ty_ptr(SC_STORAGE_BUFFER, t_i32)
  let t_ptr_wg_i32 = b.ty_ptr(SC_WORKGROUP, t_i32)
  let t_rt_i32 = b.ty_runtime_array(t_i32)
  let t_sb_struct = b.ty_struct([t_rt_i32])
  let t_ptr_sb_struct = b.ty_ptr(SC_STORAGE_BUFFER, t_sb_struct)

  let t_arr16 = b.ty_array(t_i32, c_16)
  let t_arr64 = b.ty_array(t_i32, c_64)
  let t_ptr_wg_arr16 = b.ty_ptr(SC_WORKGROUP, t_arr16)
  let t_ptr_wg_arr64 = b.ty_ptr(SC_WORKGROUP, t_arr64)

  let v_local_id = b.global_var(t_ptr_in_uvec3, SC_INPUT)
  let v_global_id = b.global_var(t_ptr_in_uvec3, SC_INPUT)
  let v_wg_id = b.global_var(t_ptr_in_uvec3, SC_INPUT)
  let v_data = b.global_var(t_ptr_sb_struct, SC_STORAGE_BUFFER)
  let v_global_hist = b.global_var(t_ptr_sb_struct, SC_STORAGE_BUFFER)
  let v_wg_totals = b.global_var(t_ptr_sb_struct, SC_STORAGE_BUFFER)
  let v_local_hist = b.global_var(t_ptr_wg_arr16, SC_WORKGROUP)
  let v_red_buf = b.global_var(t_ptr_wg_arr64, SC_WORKGROUP)

  b.decorate(v_local_id, DEC_BUILTIN, [BUILTIN_LOCAL_INVOCATION_ID])
  b.decorate(v_global_id, DEC_BUILTIN, [BUILTIN_GLOBAL_INVOCATION_ID])
  b.decorate(v_wg_id, DEC_BUILTIN, [BUILTIN_WORKGROUP_ID])
  b.decorate(v_data, DEC_DESCRIPTOR_SET, [0])
  b.decorate(v_data, DEC_BINDING, [0])
  b.decorate(v_global_hist, DEC_DESCRIPTOR_SET, [0])
  b.decorate(v_global_hist, DEC_BINDING, [1])
  b.decorate(v_wg_totals, DEC_DESCRIPTOR_SET, [0])
  b.decorate(v_wg_totals, DEC_BINDING, [2])

  let fn_id = b.begin_func(t_void, t_fn)
  b.entry_point(EXEC_MODEL_GLCOMPUTE, fn_id, "histogram_reduce", [
    v_local_id, v_global_id, v_wg_id,
  ])
  b.local_size(fn_id, 64, 1, 1)

  let b_entry = b.reserve_id()
  let b_z_then = b.reserve_id()
  let b_z_after = b.reserve_id()
  let b_h_hdr = b.reserve_id()
  let b_h_body = b.reserve_id()
  let b_h_done = b.reserve_id()
  let b_g_then = b.reserve_id()
  let b_g_else = b.reserve_id()
  let b_red_sync = b.reserve_id()
  let b_red_hdr = b.reserve_id()
  let b_red_body = b.reserve_id()
  let b_red_upd = b.reserve_id()
  let b_red_latch = b.reserve_id()
  let b_red_done = b.reserve_id()
  let b_write_tot = b.reserve_id()
  let b_exit = b.reserve_id()

  let i_next_id = b.reserve_id()
  let s_next_id = b.reserve_id()

  b.label(b_entry)
  let lvec = b.op(OP_LOAD, t_uvec3, [v_local_id])
  let gvec = b.op(OP_LOAD, t_uvec3, [v_global_id])
  let wvec = b.op(OP_LOAD, t_uvec3, [v_wg_id])
  let tid = b.op(OP_COMPOSITE_EXTRACT, t_i32, [lvec, 0])
  let gid = b.op(OP_COMPOSITE_EXTRACT, t_i32, [gvec, 0])
  let wg = b.op(OP_COMPOSITE_EXTRACT, t_i32, [wvec, 0])
  let is_lt16 = b.op(OP_S_LESS_THAN, t_bool, [tid, c_16])
  b.void_op(OP_BRANCH_CONDITIONAL, [is_lt16, b_z_then, b_z_after])

  b.label(b_z_then)
  b.void_op(OP_STORE, [b.op(OP_ACCESS_CHAIN, t_ptr_wg_i32, [v_local_hist, tid]), c_0])
  b.void_op(OP_BRANCH, [b_z_after])

  b.label(b_z_after)
  b.void_op(OP_CONTROL_BARRIER, [c_2, c_2, c_sem])
  b.void_op(OP_BRANCH, [b_h_hdr])

  // Histogram accumulation loop: 4 items per thread
  b.label(b_h_hdr)
  let i = b.phi(t_i32, [(c_0, b_z_after), (i_next_id, b_h_body)])
  let i_cond = b.op(OP_S_LESS_THAN, t_bool, [i, c_4])
  b.void_op(OP_BRANCH_CONDITIONAL, [i_cond, b_h_body, b_h_done])

  b.label(b_h_body)
  let idx = b.op(OP_I_ADD, t_i32, [b.op(OP_I_MUL, t_i32, [gid, c_4]), i])
  let val = b.op(OP_LOAD, t_i32, [b.op(OP_ACCESS_CHAIN, t_ptr_sb_i32, [v_data, c_0, idx])])
  let bin = b.op(OP_BITWISE_AND, t_i32, [val, c_15])
  let p_lbin = b.op(OP_ACCESS_CHAIN, t_ptr_wg_i32, [v_local_hist, bin])
  let _ = b.op(OP_ATOMIC_I_ADD, t_i32, [p_lbin, c_2, c_0, c_1])
  b.op_with_id(i_next_id, OP_I_ADD, t_i32, [i, c_1])
  b.void_op(OP_BRANCH, [b_h_hdr])

  b.label(b_h_done)
  b.void_op(OP_MEMORY_BARRIER, [c_2, c_sem])
  b.void_op(OP_CONTROL_BARRIER, [c_2, c_2, c_sem])
  b.void_op(OP_BRANCH_CONDITIONAL, [is_lt16, b_g_then, b_g_else])

  b.label(b_g_then)
  let cnt = b.op(OP_LOAD, t_i32, [b.op(OP_ACCESS_CHAIN, t_ptr_wg_i32, [v_local_hist, tid])])
  let p_gbin = b.op(OP_ACCESS_CHAIN, t_ptr_sb_i32, [v_global_hist, c_0, tid])
  let _ = b.op(OP_ATOMIC_I_ADD, t_i32, [p_gbin, c_1, c_0, cnt])
  b.void_op(OP_STORE, [b.op(OP_ACCESS_CHAIN, t_ptr_wg_i32, [v_red_buf, tid]), cnt])
  b.void_op(OP_BRANCH, [b_red_sync])

  b.label(b_g_else)
  b.void_op(OP_STORE, [b.op(OP_ACCESS_CHAIN, t_ptr_wg_i32, [v_red_buf, tid]), c_0])
  b.void_op(OP_BRANCH, [b_red_sync])

  b.label(b_red_sync)
  b.void_op(OP_CONTROL_BARRIER, [c_2, c_2, c_sem])
  b.void_op(OP_BRANCH, [b_red_hdr])

  // Tree reduction of local histogram counts
  b.label(b_red_hdr)
  let stride = b.phi(t_i32, [(c_32, b_red_sync), (s_next_id, b_red_latch)])
  let s_cond = b.op(OP_S_GREATER_THAN, t_bool, [stride, c_0])
  b.void_op(OP_BRANCH_CONDITIONAL, [s_cond, b_red_body, b_red_done])

  b.label(b_red_body)
  let r_act = b.op(OP_S_LESS_THAN, t_bool, [tid, stride])
  b.void_op(OP_BRANCH_CONDITIONAL, [r_act, b_red_upd, b_red_latch])

  b.label(b_red_upd)
  let p0 = b.op(OP_ACCESS_CHAIN, t_ptr_wg_i32, [v_red_buf, tid])
  let p1 = b.op(OP_ACCESS_CHAIN, t_ptr_wg_i32, [v_red_buf, b.op(OP_I_ADD, t_i32, [tid, stride])])
  let s0 = b.op(OP_LOAD, t_i32, [p0])
  let s1 = b.op(OP_LOAD, t_i32, [p1])
  b.void_op(OP_STORE, [p0, b.op(OP_I_ADD, t_i32, [s0, s1])])
  b.void_op(OP_BRANCH, [b_red_latch])

  b.label(b_red_latch)
  b.void_op(OP_CONTROL_BARRIER, [c_2, c_2, c_sem])
  b.op_with_id(s_next_id, OP_SHIFT_RIGHT_ARITHMETIC, t_i32, [stride, c_1])
  b.void_op(OP_BRANCH, [b_red_hdr])

  b.label(b_red_done)
  let is_z = b.op(OP_I_EQUAL, t_bool, [tid, c_0])
  b.void_op(OP_BRANCH_CONDITIONAL, [is_z, b_write_tot, b_exit])

  b.label(b_write_tot)
  let tot = b.op(OP_LOAD, t_i32, [b.op(OP_ACCESS_CHAIN, t_ptr_wg_i32, [v_red_buf, c_0])])
  b.void_op(OP_STORE, [b.op(OP_ACCESS_CHAIN, t_ptr_sb_i32, [v_wg_totals, c_0, wg]), tot])
  b.void_op(OP_BRANCH, [b_exit])

  b.label(b_exit)
  b.void_op(OP_RETURN, [])
  b.end_func()

  b.finish()
}
