///|
pub enum LlvmType {
  VoidTy
  IntTy(Int)
  FloatTy
  DoubleTy
  PtrTy
  LabelTy
  ArrayTy(Int, LlvmType)
  VecTy(Int, LlvmType)
  StructTy(Bool, Array[LlvmType])
  NamedStructTy(String)
}

///|
pub struct SsaVal {
  id : Int
  name : String
  mut ty : LlvmType
  mut def_bb : Int
  mut uses : Int
  mut is_resolved : Bool
}

///|
pub enum Operand {
  SsaRef(SsaVal)
  ConstInt(Int64)
  ConstFloat(String)
  ConstBool(Bool)
  GlobalRef(String)
  NullPtr
  UndefVal
  PoisonVal
  ZeroInit
  ConstArray(Array[(LlvmType, Operand)])
  ConstVec(Array[(LlvmType, Operand)])
  ConstStruct(Array[(LlvmType, Operand)])
}

///|
pub struct PhiIncoming {
  val : Operand
  bb : BasicBlock
}

///|
pub struct SwitchCase {
  ty : LlvmType
  val : Operand
  target : BasicBlock
}

///|
pub enum InstrOp {
  OpAlloca(LlvmType, Int)
  OpLoad(LlvmType, Operand, Int)
  OpStore(LlvmType, Operand, Operand, Int)
  OpBin(String, LlvmType, Operand, Operand, Int)
  OpICmp(String, LlvmType, Operand, Operand)
  OpFCmp(String, LlvmType, Operand, Operand)
  OpCast(String, LlvmType, Operand, LlvmType)
  OpSelect(LlvmType, Operand, Operand, Operand)
  OpPhi(LlvmType, Array[PhiIncoming])
  OpGep(Bool, LlvmType, Operand, Array[(LlvmType, Operand)])
  OpCall(Bool, LlvmType, String, Array[(LlvmType, Operand)])
  OpExtractValue(LlvmType, Operand, Array[Int])
  OpInsertValue(LlvmType, Operand, LlvmType, Operand, Array[Int])
  OpExtractElem(LlvmType, Operand, Operand)
  OpInsertElem(LlvmType, Operand, Operand, Operand)
  OpShuffleVec(LlvmType, Operand, Operand, Operand)
  OpBrUncond(BasicBlock)
  OpBrCond(Operand, BasicBlock, BasicBlock)
  OpSwitch(LlvmType, Operand, BasicBlock, Array[SwitchCase])
  OpRetVoid
  OpRetVal(LlvmType, Operand)
  OpUnreachable
}

///|
pub struct Instruction {
  uid : Int
  result_ssa : SsaVal?
  op : InstrOp
}

///|
pub struct BasicBlock {
  id : Int
  name : String
  instrs : Array[Instruction]
  preds : Array[BasicBlock]
  succs : Array[BasicBlock]
  mut defined : Bool
  mut rpo_index : Int
}

///|
pub struct LlvmParam {
  ty : LlvmType
  ssa : SsaVal
  attrs : Array[String]
}

///|
pub struct LlvmFunction {
  name : String
  is_decl : Bool
  ret_ty : LlvmType
  params : Array[LlvmParam]
  mut is_vararg : Bool
  blocks : Array[BasicBlock]
  ssa_map : @hashmap.HashMap[String, SsaVal]
  block_map : @hashmap.HashMap[String, BasicBlock]
  mut next_ssa_id : Int
  mut next_instr_id : Int
}

///|
pub struct GlobalVar {
  name : String
  is_const : Bool
  ty : LlvmType
  init_val : Operand?
  align : Int
}

///|
pub struct TypeDef {
  name : String
  ty : LlvmType
}

///|
pub struct LlvmModule {
  mut source_filename : String
  mut datalayout : String
  mut triple : String
  type_defs : Array[TypeDef]
  globals : Array[GlobalVar]
  functions : Array[LlvmFunction]
}

///|
pub fn LlvmFunction::new(
  name : String,
  is_decl : Bool,
  ret_ty : LlvmType,
) -> LlvmFunction {
  {
    name,
    is_decl,
    ret_ty,
    params: [],
    is_vararg: false,
    blocks: [],
    ssa_map: @hashmap.HashMap([], capacity=32),
    block_map: @hashmap.HashMap([], capacity=16),
    next_ssa_id: 1,
    next_instr_id: 1,
  }
}

///|
pub fn LlvmFunction::get_or_forward_ssa(
  self : LlvmFunction,
  name : String,
  ty : LlvmType,
) -> SsaVal {
  match self.ssa_map.get(name) {
    Some(v) => v
    None => {
      let v : SsaVal = {
        id: self.next_ssa_id,
        name,
        ty,
        def_bb: -1,
        uses: 0,
        is_resolved: false,
      }
      self.next_ssa_id += 1
      self.ssa_map.set(name, v)
      v
    }
  }
}

///|
pub fn LlvmFunction::define_ssa(
  self : LlvmFunction,
  name : String,
  ty : LlvmType,
  bb_id : Int,
) -> SsaVal {
  match self.ssa_map.get(name) {
    Some(v) => {
      v.ty = ty
      v.def_bb = bb_id
      v.is_resolved = true
      v
    }
    None => {
      let v : SsaVal = {
        id: self.next_ssa_id,
        name,
        ty,
        def_bb: bb_id,
        uses: 0,
        is_resolved: true,
      }
      self.next_ssa_id += 1
      self.ssa_map.set(name, v)
      v
    }
  }
}

///|
pub fn LlvmFunction::get_or_forward_block(
  self : LlvmFunction,
  name : String,
) -> BasicBlock {
  match self.block_map.get(name) {
    Some(bb) => bb
    None => {
      let bb : BasicBlock = {
        id: self.blocks.length(),
        name,
        instrs: [],
        preds: [],
        succs: [],
        defined: false,
        rpo_index: -1,
      }
      self.block_map.set(name, bb)
      self.blocks.push(bb)
      bb
    }
  }
}

///|
pub fn LlvmFunction::define_block(
  self : LlvmFunction,
  name : String,
) -> BasicBlock {
  let bb = self.get_or_forward_block(name)
  bb.defined = true
  bb
}
