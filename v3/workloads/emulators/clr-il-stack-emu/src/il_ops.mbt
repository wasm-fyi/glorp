/// CIL instruction set, exception-handling clauses, generic substitution, and label builder

pub struct MethodRef {
  owner : ClrType
  name : String
  method_args : Array[ClrType]
}

pub struct FieldRef {
  owner : ClrType
  name : String
}

pub enum EhKind {
  EhCatch(ClrType)
  EhFinally
}

pub struct EhClause {
  kind : EhKind
  try_start : Int
  try_end : Int
  handler_start : Int
  handler_end : Int
}

pub enum IlOp {
  LdcI4(Int)
  LdcI8(Int64)
  LdNull
  LdArg(Int)
  LdLoc(Int)
  StLoc(Int)
  Add
  Sub
  Mul
  Div
  Rem
  And
  Or
  Xor
  Shl
  Shr
  ConvI8
  Ceq
  Clt
  Cgt
  Br(Int)
  BrFalse(Int)
  BrTrue(Int)
  Blt(Int)
  Bgt(Int)
  Ret
  Dup
  Pop
  NewObj(MethodRef)
  Box(ClrType)
  UnboxAny(ClrType)
  IsInst(ClrType)
  LdFld(FieldRef)
  StFld(FieldRef)
  LdSFld(FieldRef)
  StSFld(FieldRef)
  NewArr(ClrType)
  LdLen
  LdElem(ClrType)
  StElem(ClrType)
  Call(MethodRef)
  CallVirt(MethodRef)
  Throw
  Rethrow
  Leave(Int)
  EndFinally
}

pub fn mref(
  owner : ClrType,
  name : String,
  method_args? : Array[ClrType] = [],
) -> MethodRef {
  { owner, name, method_args }
}

pub fn fref(owner : ClrType, name : String) -> FieldRef {
  { owner, name }
}

pub fn substitute_mref(
  r : MethodRef,
  cargs : Array[ClrType],
  margs : Array[ClrType],
) -> MethodRef {
  let new_margs : Array[ClrType] = []
  for i = 0; i < r.method_args.length(); i = i + 1 {
    new_margs.push(substitute_type(r.method_args[i], cargs, margs))
  }
  { owner: substitute_type(r.owner, cargs, margs), name: r.name, method_args: new_margs }
}

pub fn substitute_fref(
  r : FieldRef,
  cargs : Array[ClrType],
  margs : Array[ClrType],
) -> FieldRef {
  { owner: substitute_type(r.owner, cargs, margs), name: r.name }
}

pub fn substitute_op(
  op : IlOp,
  cargs : Array[ClrType],
  margs : Array[ClrType],
) -> IlOp {
  match op {
    NewObj(mr) => NewObj(substitute_mref(mr, cargs, margs))
    Box(t) => Box(substitute_type(t, cargs, margs))
    UnboxAny(t) => UnboxAny(substitute_type(t, cargs, margs))
    IsInst(t) => IsInst(substitute_type(t, cargs, margs))
    LdFld(fr) => LdFld(substitute_fref(fr, cargs, margs))
    StFld(fr) => StFld(substitute_fref(fr, cargs, margs))
    LdSFld(fr) => LdSFld(substitute_fref(fr, cargs, margs))
    StSFld(fr) => StSFld(substitute_fref(fr, cargs, margs))
    NewArr(t) => NewArr(substitute_type(t, cargs, margs))
    LdElem(t) => LdElem(substitute_type(t, cargs, margs))
    StElem(t) => StElem(substitute_type(t, cargs, margs))
    Call(mr) => Call(substitute_mref(mr, cargs, margs))
    CallVirt(mr) => CallVirt(substitute_mref(mr, cargs, margs))
    _ => op
  }
}

pub fn substitute_eh(
  eh : EhClause,
  cargs : Array[ClrType],
  margs : Array[ClrType],
) -> EhClause {
  let kind = match eh.kind {
    EhCatch(t) => EhCatch(substitute_type(t, cargs, margs))
    EhFinally => EhFinally
  }
  {
    kind,
    try_start: eh.try_start,
    try_end: eh.try_end,
    handler_start: eh.handler_start,
    handler_end: eh.handler_end,
  }
}

/// Symbolic label IL builder
pub enum RawIl {
  Exact(IlOp)
  RBr(Int)
  RBrFalse(Int)
  RBrTrue(Int)
  RBlt(Int)
  RBgt(Int)
  RLeave(Int)
}

pub struct RawEh {
  kind : EhKind
  try_start : Int
  try_end : Int
  handler_start : Int
  handler_end : Int
}

pub struct IlBuilder {
  ops : Array[RawIl]
  label_pcs : Array[Int]
  ehs : Array[RawEh]
}

pub fn IlBuilder::new() -> IlBuilder {
  { ops: [], label_pcs: [], ehs: [] }
}

pub fn IlBuilder::new_label(self : IlBuilder) -> Int {
  let id = self.label_pcs.length()
  self.label_pcs.push(-1)
  id
}

pub fn IlBuilder::bind(self : IlBuilder, lbl : Int) -> Unit {
  self.label_pcs[lbl] = self.ops.length()
}

pub fn IlBuilder::emit(self : IlBuilder, op : IlOp) -> Unit {
  self.ops.push(Exact(op))
}

pub fn IlBuilder::br(self : IlBuilder, lbl : Int) -> Unit {
  self.ops.push(RBr(lbl))
}

pub fn IlBuilder::brfalse(self : IlBuilder, lbl : Int) -> Unit {
  self.ops.push(RBrFalse(lbl))
}

pub fn IlBuilder::brtrue(self : IlBuilder, lbl : Int) -> Unit {
  self.ops.push(RBrTrue(lbl))
}

pub fn IlBuilder::blt(self : IlBuilder, lbl : Int) -> Unit {
  self.ops.push(RBlt(lbl))
}

pub fn IlBuilder::bgt(self : IlBuilder, lbl : Int) -> Unit {
  self.ops.push(RBgt(lbl))
}

pub fn IlBuilder::leave(self : IlBuilder, lbl : Int) -> Unit {
  self.ops.push(RLeave(lbl))
}

pub fn IlBuilder::add_catch(
  self : IlBuilder,
  catch_ty : ClrType,
  try_start : Int,
  try_end : Int,
  handler_start : Int,
  handler_end : Int,
) -> Unit {
  self.ehs.push({
    kind: EhCatch(catch_ty),
    try_start,
    try_end,
    handler_start,
    handler_end,
  })
}

pub fn IlBuilder::add_finally(
  self : IlBuilder,
  try_start : Int,
  try_end : Int,
  handler_start : Int,
  handler_end : Int,
) -> Unit {
  self.ehs.push({
    kind: EhFinally,
    try_start,
    try_end,
    handler_start,
    handler_end,
  })
}

fn IlBuilder::resolve(self : IlBuilder, lbl : Int) -> Int {
  let pc = self.label_pcs[lbl]
  if pc < 0 {
    abort("unbound IL label")
  }
  pc
}

pub fn IlBuilder::build(self : IlBuilder) -> (Array[IlOp], Array[EhClause]) {
  let code : Array[IlOp] = []
  for i = 0; i < self.ops.length(); i = i + 1 {
    let op = match self.ops[i] {
      Exact(x) => x
      RBr(l) => Br(self.resolve(l))
      RBrFalse(l) => BrFalse(self.resolve(l))
      RBrTrue(l) => BrTrue(self.resolve(l))
      RBlt(l) => Blt(self.resolve(l))
      RBgt(l) => Bgt(self.resolve(l))
      RLeave(l) => Leave(self.resolve(l))
    }
    code.push(op)
  }
  let clauses : Array[EhClause] = []
  for i = 0; i < self.ehs.length(); i = i + 1 {
    let e = self.ehs[i]
    clauses.push({
      kind: e.kind,
      try_start: self.resolve(e.try_start),
      try_end: self.resolve(e.try_end),
      handler_start: self.resolve(e.handler_start),
      handler_end: self.resolve(e.handler_end),
    })
  }
  (code, clauses)
}
