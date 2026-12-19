/// Smalltalk-80 BlueBook bytecode instruction set and compiled method builder.

pub enum Instr {
  PushReceiver
  PushTemp(Int, Int) // (lexical_depth, slot_index)
  StoreTemp(Int, Int) // (lexical_depth, slot_index), leaves value on stack
  PushInstVar(Int)
  StoreInstVar(Int) // leaves value on stack
  PushLiteral(Int)
  PushSmallInt(Int64)
  PushBool(Bool)
  PushNil
  Send(String, Int, Int) // (selector, argc, pic_slot)
  SuperSend(String, Int, Int) // (selector, argc, pic_slot)
  BlockCopy(Int, Int, Int) // (argc, num_locals, end_pc)
  ReturnTop
  BlockReturn // non-local return (^expr) from block to home method context
  Jump(Int)
  JumpIfFalse(Int)
  Pop
  Dup
}

pub struct CompiledMethod {
  selector : String
  defining_class_id : Int
  argc : Int
  num_temps : Int
  primitive : Int // 0 = pure bytecode, >0 = BlueBook primitive index
  literals : Array[StOop]
  code : Array[Instr]
}

pub struct MethodBuilder {
  selector : String
  defining_class_id : Int
  argc : Int
  num_temps : Int
  primitive : Int
  literals : Array[StOop]
  code : Array[Instr]
  pic : PicTable
}

pub fn MethodBuilder::new(
  selector : String,
  defining_class_id : Int,
  argc : Int,
  num_temps : Int,
  pic : PicTable,
  primitive? : Int = 0,
) -> MethodBuilder {
  {
    selector,
    defining_class_id,
    argc,
    num_temps,
    primitive,
    literals: [],
    code: [],
    pic,
  }
}

pub fn MethodBuilder::pc(self : MethodBuilder) -> Int {
  self.code.length()
}

pub fn MethodBuilder::emit(self : MethodBuilder, instr : Instr) -> Unit {
  self.code.push(instr)
}

pub fn MethodBuilder::add_literal(self : MethodBuilder, lit : StOop) -> Int {
  let idx = self.literals.length()
  self.literals.push(lit)
  idx
}

pub fn MethodBuilder::emit_push_lit(self : MethodBuilder, lit : StOop) -> Unit {
  let idx = self.add_literal(lit)
  self.code.push(PushLiteral(idx))
}

pub fn MethodBuilder::emit_send(
  self : MethodBuilder,
  selector : String,
  argc : Int,
) -> Unit {
  let slot = self.pic.alloc_slot()
  self.code.push(Send(selector, argc, slot))
}

pub fn MethodBuilder::emit_super_send(
  self : MethodBuilder,
  selector : String,
  argc : Int,
) -> Unit {
  let slot = self.pic.alloc_slot()
  self.code.push(SuperSend(selector, argc, slot))
}

/// Emit a jump placeholder and return its instruction index for later patching.
pub fn MethodBuilder::emit_jump_placeholder(self : MethodBuilder) -> Int {
  let idx = self.code.length()
  self.code.push(Jump(0))
  idx
}

pub fn MethodBuilder::emit_jump_if_false_placeholder(
  self : MethodBuilder,
) -> Int {
  let idx = self.code.length()
  self.code.push(JumpIfFalse(0))
  idx
}

pub fn MethodBuilder::patch_jump(self : MethodBuilder, idx : Int) -> Unit {
  let target = self.code.length()
  match self.code[idx] {
    Jump(_) => self.code[idx] = Jump(target)
    JumpIfFalse(_) => self.code[idx] = JumpIfFalse(target)
    _ => abort("patch_jump on non-jump instruction")
  }
}

pub fn MethodBuilder::patch_jump_to(
  self : MethodBuilder,
  idx : Int,
  target : Int,
) -> Unit {
  match self.code[idx] {
    Jump(_) => self.code[idx] = Jump(target)
    JumpIfFalse(_) => self.code[idx] = JumpIfFalse(target)
    _ => abort("patch_jump_to on non-jump instruction")
  }
}

/// Emit an inline block closure using `BlockCopy` and patch its `end_pc`.
pub fn MethodBuilder::emit_block(
  self : MethodBuilder,
  argc : Int,
  num_locals : Int,
  body : (MethodBuilder) -> Unit,
) -> Unit {
  let hdr_idx = self.code.length()
  self.code.push(BlockCopy(argc, num_locals, 0))
  body(self)
  let end_pc = self.code.length()
  self.code[hdr_idx] = BlockCopy(argc, num_locals, end_pc)
}

pub fn MethodBuilder::build(self : MethodBuilder) -> CompiledMethod {
  {
    selector: self.selector,
    defining_class_id: self.defining_class_id,
    argc: self.argc,
    num_temps: self.num_temps,
    primitive: self.primitive,
    literals: self.literals,
    code: self.code,
  }
}
