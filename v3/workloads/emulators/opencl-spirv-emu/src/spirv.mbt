/// Cleanroom SPIR-V 1.x binary word-stream parser, type/constant/decoration tables,
/// and basic-block CFG builder.

pub const SPIRV_MAGIC : Int = 0x07230203

// Capabilities / Addressing / Memory Model / Execution Models & Modes
pub const CAP_SHADER : Int = 1
pub const CAP_KERNEL : Int = 6
pub const ADDR_LOGICAL : Int = 0
pub const MEM_GLSL450 : Int = 1
pub const EXEC_MODEL_GLCOMPUTE : Int = 5
pub const EXEC_MODEL_KERNEL : Int = 6
pub const EXEC_MODE_LOCAL_SIZE : Int = 17

// Decorations
pub const DEC_BLOCK : Int = 2
pub const DEC_ARRAY_STRIDE : Int = 6
pub const DEC_BUILTIN : Int = 11
pub const DEC_BINDING : Int = 33
pub const DEC_DESCRIPTOR_SET : Int = 34

// SPIR-V Opcodes
pub const OP_NOP : Int = 0
pub const OP_NAME : Int = 5
pub const OP_MEMBER_NAME : Int = 6
pub const OP_STRING : Int = 7
pub const OP_MEMORY_MODEL : Int = 14
pub const OP_ENTRY_POINT : Int = 15
pub const OP_EXECUTION_MODE : Int = 16
pub const OP_CAPABILITY : Int = 17
pub const OP_TYPE_VOID : Int = 19
pub const OP_TYPE_BOOL : Int = 20
pub const OP_TYPE_INT : Int = 21
pub const OP_TYPE_FLOAT : Int = 22
pub const OP_TYPE_VECTOR : Int = 23
pub const OP_TYPE_ARRAY : Int = 28
pub const OP_TYPE_RUNTIME_ARRAY : Int = 29
pub const OP_TYPE_STRUCT : Int = 30
pub const OP_TYPE_POINTER : Int = 32
pub const OP_TYPE_FUNCTION : Int = 33
pub const OP_CONSTANT_TRUE : Int = 41
pub const OP_CONSTANT_FALSE : Int = 42
pub const OP_CONSTANT : Int = 43
pub const OP_CONSTANT_COMPOSITE : Int = 44
pub const OP_FUNCTION : Int = 54
pub const OP_FUNCTION_PARAMETER : Int = 55
pub const OP_FUNCTION_END : Int = 56
pub const OP_VARIABLE : Int = 59
pub const OP_LOAD : Int = 61
pub const OP_STORE : Int = 62
pub const OP_ACCESS_CHAIN : Int = 65
pub const OP_IN_BOUNDS_ACCESS_CHAIN : Int = 66
pub const OP_DECORATE : Int = 71
pub const OP_MEMBER_DECORATE : Int = 72
pub const OP_VECTOR_EXTRACT_DYNAMIC : Int = 77
pub const OP_COMPOSITE_CONSTRUCT : Int = 80
pub const OP_COMPOSITE_EXTRACT : Int = 81
pub const OP_CONVERT_F_TO_U : Int = 109
pub const OP_CONVERT_F_TO_S : Int = 110
pub const OP_CONVERT_S_TO_F : Int = 111
pub const OP_CONVERT_U_TO_F : Int = 112
pub const OP_U_CONVERT : Int = 113
pub const OP_S_CONVERT : Int = 114
pub const OP_BITCAST : Int = 124
pub const OP_S_NEGATE : Int = 126
pub const OP_F_NEGATE : Int = 127
pub const OP_I_ADD : Int = 128
pub const OP_F_ADD : Int = 129
pub const OP_I_SUB : Int = 130
pub const OP_F_SUB : Int = 131
pub const OP_I_MUL : Int = 132
pub const OP_F_MUL : Int = 133
pub const OP_U_DIV : Int = 134
pub const OP_S_DIV : Int = 135
pub const OP_F_DIV : Int = 136
pub const OP_U_MOD : Int = 137
pub const OP_S_REM : Int = 138
pub const OP_LOGICAL_EQUAL : Int = 164
pub const OP_LOGICAL_NOT_EQUAL : Int = 165
pub const OP_LOGICAL_OR : Int = 166
pub const OP_LOGICAL_AND : Int = 167
pub const OP_LOGICAL_NOT : Int = 168
pub const OP_SELECT : Int = 169
pub const OP_I_EQUAL : Int = 170
pub const OP_I_NOT_EQUAL : Int = 171
pub const OP_U_GREATER_THAN : Int = 172
pub const OP_S_GREATER_THAN : Int = 173
pub const OP_U_GREATER_THAN_EQUAL : Int = 174
pub const OP_S_GREATER_THAN_EQUAL : Int = 175
pub const OP_U_LESS_THAN : Int = 176
pub const OP_S_LESS_THAN : Int = 177
pub const OP_U_LESS_THAN_EQUAL : Int = 178
pub const OP_S_LESS_THAN_EQUAL : Int = 179
pub const OP_F_ORD_EQUAL : Int = 180
pub const OP_F_ORD_NOT_EQUAL : Int = 181
pub const OP_F_ORD_LESS_THAN : Int = 184
pub const OP_F_ORD_GREATER_THAN : Int = 186
pub const OP_F_ORD_LESS_THAN_EQUAL : Int = 188
pub const OP_F_ORD_GREATER_THAN_EQUAL : Int = 190
pub const OP_SHIFT_RIGHT_LOGICAL : Int = 194
pub const OP_SHIFT_RIGHT_ARITHMETIC : Int = 195
pub const OP_SHIFT_LEFT_LOGICAL : Int = 196
pub const OP_BITWISE_OR : Int = 197
pub const OP_BITWISE_XOR : Int = 198
pub const OP_BITWISE_AND : Int = 199
pub const OP_NOT : Int = 200
pub const OP_CONTROL_BARRIER : Int = 224
pub const OP_MEMORY_BARRIER : Int = 225
pub const OP_ATOMIC_EXCHANGE : Int = 229
pub const OP_ATOMIC_I_ADD : Int = 234
pub const OP_ATOMIC_U_MIN : Int = 236
pub const OP_ATOMIC_U_MAX : Int = 238
pub const OP_PHI : Int = 245
pub const OP_LABEL : Int = 248
pub const OP_BRANCH : Int = 249
pub const OP_BRANCH_CONDITIONAL : Int = 250
pub const OP_RETURN : Int = 253
pub const OP_RETURN_VALUE : Int = 254
pub const OP_UNREACHABLE : Int = 255

pub enum SpirvType {
  TyVoid
  TyBool
  TyInt(Int, Int) // width, signedness
  TyFloat(Int) // width
  TyVector(Int, Int) // elem_type, count
  TyArray(Int, Int) // elem_type, length_const_id
  TyRuntimeArray(Int) // elem_type
  TyStruct(Array[Int]) // member_types
  TyPointer(Int, Int) // storage_class, pointee_type
  TyFunction(Int, Array[Int]) // ret_type, param_types
}

pub enum SpirvConst {
  ConstBool(Bool)
  ConstInt(Int)
  ConstInt64(Int64)
  ConstFloat(Int) // raw 32-bit IEEE-754 bits
  ConstComposite(Int, Array[Int]) // type_id, constituent_ids
}

pub struct SpirvVar {
  id : Int
  type_id : Int
  pointee_type : Int
  storage_class : Int
  init_id : Int
  mut builtin : Int
  mut binding : Int
  mut descriptor_set : Int
}

pub struct SpirvInstr {
  opcode : Int
  result_type : Int
  result_id : Int
  operands : Array[Int]
}

pub struct BasicBlock {
  label_id : Int
  phis : Array[SpirvInstr]
  instrs : Array[SpirvInstr]
}

pub struct SpirvFunction {
  id : Int
  ret_type : Int
  func_type : Int
  params : Array[(Int, Int)]
  local_vars : Array[SpirvVar]
  blocks : Array[BasicBlock]
  block_map : Map[Int, Int]
}

pub struct SpirvModule {
  version : Int
  generator : Int
  bound : Int
  capabilities : Array[Int]
  mut addressing_model : Int
  mut memory_model : Int
  mut entry_exec_model : Int
  mut entry_func_id : Int
  mut entry_name : String
  entry_interfaces : Array[Int]
  mut local_size : (Int, Int, Int)
  types : Map[Int, SpirvType]
  consts : Map[Int, SpirvConst]
  vars : Map[Int, SpirvVar]
  global_var_ids : Array[Int]
  decorations : Map[Int, Array[(Int, Array[Int])]]
  names : Map[Int, String]
  functions : Map[Int, SpirvFunction]
  type_words : Map[Int, Int]
}

fn decode_spirv_string(words : Array[Int], start_idx : Int, end_idx : Int) -> (String, Int) {
  let buf = StringBuilder()
  let mut idx = start_idx
  let mut done = false
  while idx < end_idx && !done {
    let w = words[idx]
    idx = idx + 1
    let mut shift = 0
    while shift < 32 {
      let b = (w >> shift) & 0xFF
      if b == 0 {
        done = true
        break
      }
      buf.write_char(b.unsafe_to_char())
      shift = shift + 8
    }
  }
  (buf.to_string(), idx)
}

fn has_result_type_and_id(opcode : Int) -> Bool {
  match opcode {
    OP_LOAD
    | OP_ACCESS_CHAIN
    | OP_IN_BOUNDS_ACCESS_CHAIN
    | OP_VECTOR_EXTRACT_DYNAMIC
    | OP_COMPOSITE_CONSTRUCT
    | OP_COMPOSITE_EXTRACT
    | OP_CONVERT_F_TO_U
    | OP_CONVERT_F_TO_S
    | OP_CONVERT_S_TO_F
    | OP_CONVERT_U_TO_F
    | OP_U_CONVERT
    | OP_S_CONVERT
    | OP_BITCAST
    | OP_S_NEGATE
    | OP_F_NEGATE
    | OP_I_ADD
    | OP_F_ADD
    | OP_I_SUB
    | OP_F_SUB
    | OP_I_MUL
    | OP_F_MUL
    | OP_U_DIV
    | OP_S_DIV
    | OP_F_DIV
    | OP_U_MOD
    | OP_S_REM
    | OP_LOGICAL_EQUAL
    | OP_LOGICAL_NOT_EQUAL
    | OP_LOGICAL_OR
    | OP_LOGICAL_AND
    | OP_LOGICAL_NOT
    | OP_SELECT
    | OP_I_EQUAL
    | OP_I_NOT_EQUAL
    | OP_U_GREATER_THAN
    | OP_S_GREATER_THAN
    | OP_U_GREATER_THAN_EQUAL
    | OP_S_GREATER_THAN_EQUAL
    | OP_U_LESS_THAN
    | OP_S_LESS_THAN
    | OP_U_LESS_THAN_EQUAL
    | OP_S_LESS_THAN_EQUAL
    | OP_F_ORD_EQUAL
    | OP_F_ORD_NOT_EQUAL
    | OP_F_ORD_LESS_THAN
    | OP_F_ORD_GREATER_THAN
    | OP_F_ORD_LESS_THAN_EQUAL
    | OP_F_ORD_GREATER_THAN_EQUAL
    | OP_SHIFT_RIGHT_LOGICAL
    | OP_SHIFT_RIGHT_ARITHMETIC
    | OP_SHIFT_LEFT_LOGICAL
    | OP_BITWISE_OR
    | OP_BITWISE_XOR
    | OP_BITWISE_AND
    | OP_NOT
    | OP_ATOMIC_EXCHANGE
    | OP_ATOMIC_I_ADD
    | OP_ATOMIC_U_MIN
    | OP_ATOMIC_U_MAX
    | OP_PHI => true
    _ => false
  }
}

fn compute_type_words(
  types : Map[Int, SpirvType],
  consts : Map[Int, SpirvConst],
  cache : Map[Int, Int],
  ty_id : Int,
) -> Int raise SpirvTrap {
  match cache.get(ty_id) {
    Some(w) => return w
    None => ()
  }
  let ty = match types.get(ty_id) {
    Some(t) => t
    None => raise DecodeError("unknown type id " + ty_id.to_string())
  }
  let w = match ty {
    TyVoid => 0
    TyBool => 1
    TyInt(bits, _) => if bits <= 32 { 1 } else { 2 }
    TyFloat(bits) => if bits <= 32 { 1 } else { 2 }
    TyVector(elem, cnt) => cnt * compute_type_words(types, consts, cache, elem)
    TyArray(elem, len_id) => {
      let elem_w = compute_type_words(types, consts, cache, elem)
      let len = match consts.get(len_id) {
        Some(ConstInt(n)) => n
        _ => raise DecodeError("array length is not int const")
      }
      len * elem_w
    }
    TyRuntimeArray(elem) => compute_type_words(types, consts, cache, elem)
    TyStruct(members) => {
      let mut total = 0
      for i = 0; i < members.length(); i = i + 1 {
        total = total + compute_type_words(types, consts, cache, members[i])
      }
      total
    }
    TyPointer(_, _) => 1
    TyFunction(_, _) => 0
  }
  cache.set(ty_id, w)
  w
}

pub fn decode_spirv_module(words : Array[Int]) -> SpirvModule raise SpirvTrap {
  if words.length() < 5 {
    raise DecodeError("SPIR-V stream shorter than 5-word header")
  }
  if words[0] != SPIRV_MAGIC {
    raise DecodeError("invalid SPIR-V magic")
  }
  let version = words[1]
  let generator = words[2]
  let bound = words[3]
  let schema = words[4]
  if schema != 0 {
    raise DecodeError("non-zero SPIR-V schema")
  }
  if bound <= 1 {
    raise DecodeError("invalid SPIR-V ID bound")
  }

  let mod : SpirvModule = {
    version,
    generator,
    bound,
    capabilities: [],
    addressing_model: 0,
    memory_model: 0,
    entry_exec_model: 0,
    entry_func_id: -1,
    entry_name: "",
    entry_interfaces: [],
    local_size: (1, 1, 1),
    types: {},
    consts: {},
    vars: {},
    global_var_ids: [],
    decorations: {},
    names: {},
    functions: {},
    type_words: {},
  }

  let mut cur_func : SpirvFunction? = None
  let mut cur_block : BasicBlock? = None
  let mut pc = 5

  while pc < words.length() {
    let header_word = words[pc]
    let wc = (header_word.reinterpret_as_uint() >> 16).reinterpret_as_int()
    let opcode = header_word & 0xFFFF
    if wc < 1 || pc + wc > words.length() {
      raise DecodeError("invalid instruction word count at word " + pc.to_string())
    }
    let end_idx = pc + wc

    match cur_func {
      None => {
        if opcode == OP_NOP {
          ()
        } else if opcode == OP_CAPABILITY {
          mod.capabilities.push(words[pc + 1])
        } else if opcode == OP_MEMORY_MODEL {
          mod.addressing_model = words[pc + 1]
          mod.memory_model = words[pc + 2]
        } else if opcode == OP_ENTRY_POINT {
          mod.entry_exec_model = words[pc + 1]
          mod.entry_func_id = words[pc + 2]
          let (ename, next_idx) = decode_spirv_string(words, pc + 3, end_idx)
          mod.entry_name = ename
          let mut k = next_idx
          while k < end_idx {
            mod.entry_interfaces.push(words[k])
            k = k + 1
          }
        } else if opcode == OP_EXECUTION_MODE {
          let mode = words[pc + 2]
          if mode == EXEC_MODE_LOCAL_SIZE && wc >= 6 {
            mod.local_size = (words[pc + 3], words[pc + 4], words[pc + 5])
          }
        } else if opcode == OP_NAME {
          let target = words[pc + 1]
          let (nm, _) = decode_spirv_string(words, pc + 2, end_idx)
          mod.names.set(target, nm)
        } else if opcode == OP_STRING || opcode == OP_MEMBER_NAME {
          ()
        } else if opcode == OP_DECORATE {
          let target = words[pc + 1]
          let dec = words[pc + 2]
          let lits : Array[Int] = []
          for k = pc + 3; k < end_idx; k = k + 1 {
            lits.push(words[k])
          }
          let arr = match mod.decorations.get(target) {
            Some(a) => a
            None => {
              let a : Array[(Int, Array[Int])] = []
              mod.decorations.set(target, a)
              a
            }
          }
          arr.push((dec, lits))
        } else if opcode == OP_MEMBER_DECORATE {
          ()
        } else if opcode == OP_TYPE_VOID {
          mod.types.set(words[pc + 1], TyVoid)
        } else if opcode == OP_TYPE_BOOL {
          mod.types.set(words[pc + 1], TyBool)
        } else if opcode == OP_TYPE_INT {
          mod.types.set(words[pc + 1], TyInt(words[pc + 2], words[pc + 3]))
        } else if opcode == OP_TYPE_FLOAT {
          mod.types.set(words[pc + 1], TyFloat(words[pc + 2]))
        } else if opcode == OP_TYPE_VECTOR {
          mod.types.set(words[pc + 1], TyVector(words[pc + 2], words[pc + 3]))
        } else if opcode == OP_TYPE_ARRAY {
          mod.types.set(words[pc + 1], TyArray(words[pc + 2], words[pc + 3]))
        } else if opcode == OP_TYPE_RUNTIME_ARRAY {
          mod.types.set(words[pc + 1], TyRuntimeArray(words[pc + 2]))
        } else if opcode == OP_TYPE_STRUCT {
          let members : Array[Int] = []
          for k = pc + 2; k < end_idx; k = k + 1 {
            members.push(words[k])
          }
          mod.types.set(words[pc + 1], TyStruct(members))
        } else if opcode == OP_TYPE_POINTER {
          mod.types.set(words[pc + 1], TyPointer(words[pc + 2], words[pc + 3]))
        } else if opcode == OP_TYPE_FUNCTION {
          let params : Array[Int] = []
          for k = pc + 3; k < end_idx; k = k + 1 {
            params.push(words[k])
          }
          mod.types.set(words[pc + 1], TyFunction(words[pc + 2], params))
        } else if opcode == OP_CONSTANT_TRUE {
          mod.consts.set(words[pc + 2], ConstBool(true))
        } else if opcode == OP_CONSTANT_FALSE {
          mod.consts.set(words[pc + 2], ConstBool(false))
        } else if opcode == OP_CONSTANT {
          let ty_id = words[pc + 1]
          let res_id = words[pc + 2]
          match mod.types.get(ty_id) {
            Some(TyFloat(_)) => mod.consts.set(res_id, ConstFloat(words[pc + 3]))
            Some(TyInt(bits, _)) if bits == 64 && wc >= 5 => {
              let lo = words[pc + 3].to_int64() & 0xFFFFFFFFL
              let hi = words[pc + 4].to_int64() & 0xFFFFFFFFL
              mod.consts.set(res_id, ConstInt64((hi << 32) | lo))
            }
            _ => mod.consts.set(res_id, ConstInt(words[pc + 3]))
          }
        } else if opcode == OP_CONSTANT_COMPOSITE {
          let ty_id = words[pc + 1]
          let res_id = words[pc + 2]
          let elems : Array[Int] = []
          for k = pc + 3; k < end_idx; k = k + 1 {
            elems.push(words[k])
          }
          mod.consts.set(res_id, ConstComposite(ty_id, elems))
        } else if opcode == OP_VARIABLE {
          let ptr_ty_id = words[pc + 1]
          let var_id = words[pc + 2]
          let sc = words[pc + 3]
          let init_id = if wc >= 5 { words[pc + 4] } else { -1 }
          let pointee = match mod.types.get(ptr_ty_id) {
            Some(TyPointer(_, pt)) => pt
            _ => raise DecodeError("OpVariable type is not pointer")
          }
          let sv : SpirvVar = {
            id: var_id,
            type_id: ptr_ty_id,
            pointee_type: pointee,
            storage_class: sc,
            init_id,
            builtin: -1,
            binding: -1,
            descriptor_set: -1,
          }
          mod.vars.set(var_id, sv)
          mod.global_var_ids.push(var_id)
        } else if opcode == OP_FUNCTION {
          let ret_type = words[pc + 1]
          let func_id = words[pc + 2]
          let func_type = words[pc + 4]
          let fn_obj : SpirvFunction = {
            id: func_id,
            ret_type,
            func_type,
            params: [],
            local_vars: [],
            blocks: [],
            block_map: {},
          }
          cur_func = Some(fn_obj)
        } else {
          raise InvalidOpcode(opcode)
        }
      }
      Some(fn_obj) => {
        if opcode == OP_FUNCTION_END {
          match cur_block {
            Some(blk) => {
              fn_obj.block_map.set(blk.label_id, fn_obj.blocks.length())
              fn_obj.blocks.push(blk)
              cur_block = None
            }
            None => ()
          }
          mod.functions.set(fn_obj.id, fn_obj)
          cur_func = None
        } else if opcode == OP_FUNCTION_PARAMETER {
          fn_obj.params.push((words[pc + 1], words[pc + 2]))
        } else if opcode == OP_LABEL {
          match cur_block {
            Some(blk) => {
              fn_obj.block_map.set(blk.label_id, fn_obj.blocks.length())
              fn_obj.blocks.push(blk)
            }
            None => ()
          }
          let label_id = words[pc + 1]
          cur_block = Some({ label_id, phis: [], instrs: [] })
        } else if opcode == OP_VARIABLE {
          let ptr_ty_id = words[pc + 1]
          let var_id = words[pc + 2]
          let sc = words[pc + 3]
          let init_id = if wc >= 5 { words[pc + 4] } else { -1 }
          let pointee = match mod.types.get(ptr_ty_id) {
            Some(TyPointer(_, pt)) => pt
            _ => raise DecodeError("function OpVariable type is not pointer")
          }
          let sv : SpirvVar = {
            id: var_id,
            type_id: ptr_ty_id,
            pointee_type: pointee,
            storage_class: sc,
            init_id,
            builtin: -1,
            binding: -1,
            descriptor_set: -1,
          }
          fn_obj.local_vars.push(sv)
          mod.vars.set(var_id, sv)
        } else {
          let blk = match cur_block {
            Some(b) => b
            None => raise DecodeError("instruction outside basic block")
          }
          let (res_type, res_id, op_start) = if has_result_type_and_id(opcode) {
            (words[pc + 1], words[pc + 2], pc + 3)
          } else {
            (-1, -1, pc + 1)
          }
          let ops : Array[Int] = []
          for k = op_start; k < end_idx; k = k + 1 {
            ops.push(words[k])
          }
          let instr : SpirvInstr = {
            opcode,
            result_type: res_type,
            result_id: res_id,
            operands: ops,
          }
          if opcode == OP_PHI {
            blk.phis.push(instr)
          } else {
            blk.instrs.push(instr)
          }
        }
      }
    }
    pc = end_idx
  }

  // Apply decorations to variables (BuiltIn, Binding, DescriptorSet)
  for i = 0; i < mod.global_var_ids.length(); i = i + 1 {
    let vid = mod.global_var_ids[i]
    let sv = mod.vars.get(vid).unwrap()
    match mod.decorations.get(vid) {
      Some(decs) =>
        for j = 0; j < decs.length(); j = j + 1 {
          let (dec, lits) = decs[j]
          if dec == DEC_BUILTIN && lits.length() >= 1 {
            sv.builtin = lits[0]
          } else if dec == DEC_BINDING && lits.length() >= 1 {
            sv.binding = lits[0]
          } else if dec == DEC_DESCRIPTOR_SET && lits.length() >= 1 {
            sv.descriptor_set = lits[0]
          }
        }
      None => ()
    }
  }

  // Precompute type word sizes
  mod.types.each(fn(tid, _ty) {
    let _ = compute_type_words(mod.types, mod.consts, mod.type_words, tid) catch {
      _ => 1
    }
  })

  mod
}
