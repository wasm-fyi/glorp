/// BEAM register-based bytecode ISA, module representation, and label-resolving builder

pub enum Src {
  SReg(Reg)
  SLit(BeamTerm)
}

pub enum BinOp {
  OpAdd
  OpSub
  OpMul
  OpDiv
  OpRem
  OpBand
  OpBxor
  OpEq
  OpLt
  OpLe
  OpGt
}

pub enum Instr {
  Move(Reg, Src)
  Bin(Reg, BinOp, Src, Src)
  IsType(Reg, String, Src)
  PutTuple(Reg, Array[Src])
  PutList(Reg, Src, Src)
  PutMap(Reg, Array[(Src, Src)])
  MapPut(Reg, Src, Src, Src)
  MapGet(Reg, Src, Src, Int) // dst, map_src, key_src, fail_pc
  GetTupleElem(Reg, Src, Int)
  Match(Src, Pattern, Int) // src, pattern, fail_pc
  Jump(Int)
  JumpIfAtom(Src, String, Int)
  JumpIfNotTrue(Src, Int)
  Allocate(Int) // allocate n Y-slots and push call frame
  Deallocate(Int) // deallocate n Y-slots and restore call frame
  Call(Int, Int) // fn_id, arity
  CallOnly(Int, Int) // fn_id, arity (zero-stack tail call, no frame pushed)
  CallLast(Int, Int, Int) // fn_id, arity, dealloc_n (deallocates & tail-calls)
  Ret
  LoopRec(Int) // empty_pc -> wait/timeout
  LoopRecEnd(Int) // loop_pc (advances mailbox save-queue cursor!)
  RemoveMessage
  Wait(Int) // loop_pc
  WaitTimeout(Int, Int, Int) // ticks, loop_pc, after_pc
  SelfPid(Reg)
  MakeRef(Reg)
  Send(Src, Src) // pid_src, msg_src
  Spawn(Reg, Int, Array[Src]) // dst, fn_id, args
  SpawnLink(Reg, Int, Array[Src]) // dst, fn_id, args
  Monitor(Reg, Src) // dst_ref, target_pid
  Demonitor(Src)
  TrapExit(Src)
  TryCatch(Int) // catch_pc
  TryEnd
  Raise(String, Src) // class_atom, reason
  GetException(Reg, Reg) // dst_class, dst_reason
  EmitResult(String, Src) // records deterministic output into VM table
}

pub struct BeamFunction {
  id : Int
  name : String
  arity : Int
  code : Array[Instr]
}

pub struct BeamModule {
  functions : Array[BeamFunction]
  fn_by_name : Map[String, Int]
}

pub fn BeamModule::new() -> BeamModule {
  { functions: [], fn_by_name: Map::from_array([]) }
}

pub fn BeamModule::reserve_fn(self : BeamModule, name : String, arity : Int) -> Int {
  let id = self.functions.length()
  self.functions.push({ id, name, arity, code: [] })
  self.fn_by_name.set(name, id)
  id
}

pub fn BeamModule::set_fn_code(self : BeamModule, id : Int, code : Array[Instr]) -> Unit {
  let f = self.functions[id]
  self.functions[id] = { id: f.id, name: f.name, arity: f.arity, code }
}

pub fn BeamModule::fn_id(self : BeamModule, name : String) -> Int {
  match self.fn_by_name.get(name) {
    Some(id) => id
    None => abort("missing BEAM function: " + name)
  }
}

/// Symbolic label assembler for building BEAM functions cleanly
pub enum RawOp {
  Exact(Instr)
  RMapGet(Reg, Src, Src, Int) // label id
  RMatch(Src, Pattern, Int)
  RJump(Int)
  RJumpIfAtom(Src, String, Int)
  RJumpIfNotTrue(Src, Int)
  RLoopRec(Int)
  RLoopRecEnd(Int)
  RWait(Int)
  RWaitTimeout(Int, Int, Int)
  RTryCatch(Int)
}

pub struct FnBuilder {
  ops : Array[RawOp]
  label_pcs : Array[Int]
}

pub fn FnBuilder::new() -> FnBuilder {
  { ops: [], label_pcs: [] }
}

pub fn FnBuilder::new_label(self : FnBuilder) -> Int {
  let id = self.label_pcs.length()
  self.label_pcs.push(-1)
  id
}

pub fn FnBuilder::bind(self : FnBuilder, lbl : Int) -> Unit {
  self.label_pcs[lbl] = self.ops.length()
}

pub fn FnBuilder::emit(self : FnBuilder, instr : Instr) -> Unit {
  self.ops.push(Exact(instr))
}

pub fn FnBuilder::map_get(self : FnBuilder, dst : Reg, m : Src, k : Src, fail_lbl : Int) -> Unit {
  self.ops.push(RMapGet(dst, m, k, fail_lbl))
}

pub fn FnBuilder::match_pat(self : FnBuilder, src : Src, pat : Pattern, fail_lbl : Int) -> Unit {
  self.ops.push(RMatch(src, pat, fail_lbl))
}

pub fn FnBuilder::jump(self : FnBuilder, lbl : Int) -> Unit {
  self.ops.push(RJump(lbl))
}

pub fn FnBuilder::jump_if_atom(self : FnBuilder, src : Src, atom : String, lbl : Int) -> Unit {
  self.ops.push(RJumpIfAtom(src, atom, lbl))
}

pub fn FnBuilder::jump_if_not_true(self : FnBuilder, src : Src, lbl : Int) -> Unit {
  self.ops.push(RJumpIfNotTrue(src, lbl))
}

pub fn FnBuilder::loop_rec(self : FnBuilder, empty_lbl : Int) -> Unit {
  self.ops.push(RLoopRec(empty_lbl))
}

pub fn FnBuilder::loop_rec_end(self : FnBuilder, loop_lbl : Int) -> Unit {
  self.ops.push(RLoopRecEnd(loop_lbl))
}

pub fn FnBuilder::wait(self : FnBuilder, loop_lbl : Int) -> Unit {
  self.ops.push(RWait(loop_lbl))
}

pub fn FnBuilder::wait_timeout(
  self : FnBuilder,
  ticks : Int,
  loop_lbl : Int,
  after_lbl : Int,
) -> Unit {
  self.ops.push(RWaitTimeout(ticks, loop_lbl, after_lbl))
}

pub fn FnBuilder::try_catch(self : FnBuilder, catch_lbl : Int) -> Unit {
  self.ops.push(RTryCatch(catch_lbl))
}

fn FnBuilder::resolve(self : FnBuilder, lbl : Int) -> Int {
  let pc = self.label_pcs[lbl]
  if pc < 0 {
    abort("unbound label in BEAM FnBuilder")
  }
  pc
}

pub fn FnBuilder::build(self : FnBuilder) -> Array[Instr] {
  let out : Array[Instr] = []
  for i = 0; i < self.ops.length(); i = i + 1 {
    let instr = match self.ops[i] {
      Exact(ins) => ins
      RMapGet(d, m, k, l) => MapGet(d, m, k, self.resolve(l))
      RMatch(s, p, l) => Match(s, p, self.resolve(l))
      RJump(l) => Jump(self.resolve(l))
      RJumpIfAtom(s, a, l) => JumpIfAtom(s, a, self.resolve(l))
      RJumpIfNotTrue(s, l) => JumpIfNotTrue(s, self.resolve(l))
      RLoopRec(l) => LoopRec(self.resolve(l))
      RLoopRecEnd(l) => LoopRecEnd(self.resolve(l))
      RWait(l) => Wait(self.resolve(l))
      RWaitTimeout(t, ll, al) => WaitTimeout(t, self.resolve(ll), self.resolve(al))
      RTryCatch(l) => TryCatch(self.resolve(l))
    }
    out.push(instr)
  }
  out
}
