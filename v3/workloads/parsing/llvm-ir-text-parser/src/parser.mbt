///|
pub struct LlParser {
  toks : Array[LlTok]
  mut pos : Int
}

///|
pub fn LlParser::new(toks : Array[LlTok]) -> LlParser {
  { toks, pos: 0 }
}

///|
fn LlParser::peek(self : LlParser) -> LlTokKind {
  if self.pos < self.toks.length() {
    self.toks[self.pos].kind
  } else {
    Eof
  }
}

///|
fn LlParser::peek_at(self : LlParser, offset : Int) -> LlTokKind {
  let idx = self.pos + offset
  if idx >= 0 && idx < self.toks.length() {
    self.toks[idx].kind
  } else {
    Eof
  }
}

///|
fn LlParser::advance(self : LlParser) -> LlTokKind {
  let k = self.peek()
  if self.pos < self.toks.length() {
    self.pos += 1
  }
  k
}

///|
fn LlParser::skip_comma(self : LlParser) -> Bool {
  match self.peek() {
    Comma => {
      ignore(self.advance())
      true
    }
    _ => false
  }
}

///|
fn LlParser::skip_metadata_tail(self : LlParser) -> Unit {
  while self.peek() is Comma {
    match self.peek_at(1) {
      MetadataId(_) => {
        ignore(self.advance())
        ignore(self.advance())
        if self.peek() is MetadataId(_) {
          ignore(self.advance())
        }
      }
      _ => break
    }
  }
}

///|
fn is_param_or_fn_attr(w : String) -> Bool {
  match w {
    "noundef"
    | "nonnull"
    | "nocapture"
    | "readonly"
    | "writeonly"
    | "readnone"
    | "nofree"
    | "nounwind"
    | "willreturn"
    | "nosync"
    | "mustprogress"
    | "signext"
    | "zeroext"
    | "inreg"
    | "sret"
    | "byval"
    | "immarg"
    | "returned"
    | "dso_local"
    | "internal"
    | "private"
    | "external"
    | "linkonce_odr"
    | "unnamed_addr"
    | "local_unnamed_addr" => true
    _ => false
  }
}

///|
fn LlParser::skip_attrs(self : LlParser) -> Array[String] {
  let attrs : Array[String] = []
  while true {
    match self.peek() {
      Ident(w) if is_param_or_fn_attr(w) => {
        attrs.push(w)
        ignore(self.advance())
        if self.peek() is LParen {
          let mut d = 1
          ignore(self.advance())
          while d > 0 && !(self.peek() is Eof) {
            match self.advance() {
              LParen => d += 1
              RParen => d -= 1
              _ => ()
            }
          }
        }
      }
      Ident("align") | Ident("dereferenceable") => {
        attrs.push(
          match self.advance() {
            Ident(s) => s
            _ => ""
          },
        )
        if self.peek() is IntLit(_) {
          ignore(self.advance())
        } else if self.peek() is LParen {
          ignore(self.advance())
          ignore(self.advance())
          if self.peek() is RParen {
            ignore(self.advance())
          }
        }
      }
      AttrGroup(g) => {
        attrs.push("#" + g)
        ignore(self.advance())
      }
      _ => break
    }
  }
  attrs
}

///|
fn parse_int_type_name(w : String) -> Int? {
  if w.length() < 2 || w[0] != 'i' {
    return None
  }
  let mut bits = 0
  for i = 1; i < w.length(); i = i + 1 {
    let c = w[i]
    if c < '0' || c > '9' {
      return None
    }
    bits = bits * 10 + (c.to_int() - '0'.to_int())
  }
  Some(bits)
}

///|
fn LlParser::parse_type(self : LlParser) -> LlvmType {
  let base = match self.advance() {
    Ident("void") => VoidTy
    Ident("float") => FloatTy
    Ident("double") => DoubleTy
    Ident("ptr") => PtrTy
    Ident("label") => LabelTy
    Ident(w) =>
      match parse_int_type_name(w) {
        Some(bits) => IntTy(bits)
        None => NamedStructTy(w)
      }
    LocalId(name) => NamedStructTy(name)
    LBracket => {
      let count = match self.advance() {
        IntLit(n) => n.to_int()
        _ => 0
      }
      // skip `x`
      if self.peek() is Ident("x") {
        ignore(self.advance())
      }
      let elem = self.parse_type()
      if self.peek() is RBracket {
        ignore(self.advance())
      }
      ArrayTy(count, elem)
    }
    LAngle =>
      if self.peek() is LBrace {
        ignore(self.advance())
        let fields : Array[LlvmType] = []
        while !(self.peek() is RBrace) && !(self.peek() is Eof) {
          fields.push(self.parse_type())
          ignore(self.skip_comma())
        }
        if self.peek() is RBrace {
          ignore(self.advance())
        }
        if self.peek() is RAngle {
          ignore(self.advance())
        }
        StructTy(true, fields)
      } else {
        let count = match self.advance() {
          IntLit(n) => n.to_int()
          _ => 0
        }
        if self.peek() is Ident("x") {
          ignore(self.advance())
        }
        let elem = self.parse_type()
        if self.peek() is RAngle {
          ignore(self.advance())
        }
        VecTy(count, elem)
      }
    LBrace => {
      let fields : Array[LlvmType] = []
      while !(self.peek() is RBrace) && !(self.peek() is Eof) {
        fields.push(self.parse_type())
        ignore(self.skip_comma())
      }
      if self.peek() is RBrace {
        ignore(self.advance())
      }
      StructTy(false, fields)
    }
    _ => VoidTy
  }

  // Handle legacy pointer stars or addrspace
  let mut ty = base
  while self.peek() is Star {
    ignore(self.advance())
    ty = PtrTy
  }
  ty
}

///|
fn mark_use(op : Operand) -> Unit {
  match op {
    SsaRef(v) => v.uses += 1
    ConstArray(xs) | ConstVec(xs) | ConstStruct(xs) =>
      for i = 0; i < xs.length(); i = i + 1 {
        mark_use(xs[i].1)
      }
    _ => ()
  }
}

///|
fn LlParser::parse_operand(
  self : LlParser,
  fn_ctx : LlvmFunction,
  hint_ty : LlvmType,
) -> Operand {
  let op = match self.advance() {
    LocalId(name) => SsaRef(fn_ctx.get_or_forward_ssa(name, hint_ty))
    GlobalId(name) => GlobalRef(name)
    IntLit(n) => ConstInt(n)
    FloatLit(s) => ConstFloat(s)
    Ident("true") => ConstBool(true)
    Ident("false") => ConstBool(false)
    Ident("null") => NullPtr
    Ident("undef") => UndefVal
    Ident("poison") => PoisonVal
    Ident("zeroinitializer") => ZeroInit
    LBracket => {
      let items : Array[(LlvmType, Operand)] = []
      while !(self.peek() is RBracket) && !(self.peek() is Eof) {
        let ety = self.parse_type()
        let ev = self.parse_operand(fn_ctx, ety)
        items.push((ety, ev))
        ignore(self.skip_comma())
      }
      if self.peek() is RBracket {
        ignore(self.advance())
      }
      ConstArray(items)
    }
    LAngle => {
      let items : Array[(LlvmType, Operand)] = []
      while !(self.peek() is RAngle) && !(self.peek() is Eof) {
        let ety = self.parse_type()
        let ev = self.parse_operand(fn_ctx, ety)
        items.push((ety, ev))
        ignore(self.skip_comma())
      }
      if self.peek() is RAngle {
        ignore(self.advance())
      }
      ConstVec(items)
    }
    LBrace => {
      let items : Array[(LlvmType, Operand)] = []
      while !(self.peek() is RBrace) && !(self.peek() is Eof) {
        let ety = self.parse_type()
        let ev = self.parse_operand(fn_ctx, ety)
        items.push((ety, ev))
        ignore(self.skip_comma())
      }
      if self.peek() is RBrace {
        ignore(self.advance())
      }
      ConstStruct(items)
    }
    _ => UndefVal
  }
  mark_use(op)
  op
}

///|
fn LlParser::parse_align_opt(self : LlParser) -> Int {
  if self.peek() is Comma && self.peek_at(1) is Ident("align") {
    ignore(self.advance())
    ignore(self.advance())
    match self.advance() {
      IntLit(n) => n.to_int()
      _ => 1
    }
  } else {
    0
  }
}

///|
fn link_cfg(from : BasicBlock, to : BasicBlock) -> Unit {
  from.succs.push(to)
  to.preds.push(from)
}

///|
fn is_binop_name(w : String) -> Bool {
  match w {
    "add"
    | "sub"
    | "mul"
    | "udiv"
    | "sdiv"
    | "urem"
    | "srem"
    | "and"
    | "or"
    | "xor"
    | "shl"
    | "lshr"
    | "ashr"
    | "fadd"
    | "fsub"
    | "fmul"
    | "fdiv"
    | "frem" => true
    _ => false
  }
}

///|
fn is_cast_name(w : String) -> Bool {
  match w {
    "trunc"
    | "zext"
    | "sext"
    | "fptrunc"
    | "fpext"
    | "fptoui"
    | "fptosi"
    | "uitofp"
    | "sitofp"
    | "ptrtoint"
    | "inttoptr"
    | "bitcast"
    | "addrspacecast" => true
    _ => false
  }
}

///|
fn LlParser::parse_flags_mask(self : LlParser) -> Int {
  let mut mask = 0
  while true {
    match self.peek() {
      Ident("nsw") => {
        mask = mask | 1
        ignore(self.advance())
      }
      Ident("nuw") => {
        mask = mask | 2
        ignore(self.advance())
      }
      Ident("exact") => {
        mask = mask | 4
        ignore(self.advance())
      }
      Ident("fast") | Ident("nnan") | Ident("ninf") | Ident("nsz") => {
        mask = mask | 8
        ignore(self.advance())
      }
      _ => break
    }
  }
  mask
}

///|
fn LlParser::parse_instruction(
  self : LlParser,
  fn_ctx : LlvmFunction,
  bb : BasicBlock,
) -> Instruction {
  let mut lhs_name : String? = None
  if self.peek() is LocalId(name) && self.peek_at(1) is Eq {
    lhs_name = Some(name)
    ignore(self.advance())
    ignore(self.advance())
  }

  let mut is_tail = false
  if self.peek() is Ident("tail") || self.peek() is Ident("musttail") {
    is_tail = true
    ignore(self.advance())
  }

  let opcode = match self.advance() {
    Ident(w) => w
    _ => "unreachable"
  }

  let (res_ty, op) : (LlvmType, InstrOp) = match opcode {
    "alloca" => {
      let ty = self.parse_type()
      let align = self.parse_align_opt()
      self.skip_metadata_tail()
      (PtrTy, OpAlloca(ty, align))
    }
    "load" => {
      if self.peek() is Ident("volatile") {
        ignore(self.advance())
      }
      let ty = self.parse_type()
      ignore(self.skip_comma())
      let ptr_ty = self.parse_type()
      let ptr = self.parse_operand(fn_ctx, ptr_ty)
      let align = self.parse_align_opt()
      self.skip_metadata_tail()
      (ty, OpLoad(ty, ptr, align))
    }
    "store" => {
      if self.peek() is Ident("volatile") {
        ignore(self.advance())
      }
      let vty = self.parse_type()
      let val = self.parse_operand(fn_ctx, vty)
      ignore(self.skip_comma())
      let pty = self.parse_type()
      let ptr = self.parse_operand(fn_ctx, pty)
      let align = self.parse_align_opt()
      self.skip_metadata_tail()
      (VoidTy, OpStore(vty, val, ptr, align))
    }
    "getelementptr" => {
      let mut inbounds = false
      if self.peek() is Ident("inbounds") {
        inbounds = true
        ignore(self.advance())
      }
      let base_ty = self.parse_type()
      ignore(self.skip_comma())
      let ptr_ty = self.parse_type()
      let base_ptr = self.parse_operand(fn_ctx, ptr_ty)
      let indices : Array[(LlvmType, Operand)] = []
      while self.peek() is Comma {
        if self.peek_at(1) is MetadataId(_) {
          break
        }
        ignore(self.advance())
        let ity = self.parse_type()
        let iv = self.parse_operand(fn_ctx, ity)
        indices.push((ity, iv))
      }
      self.skip_metadata_tail()
      (PtrTy, OpGep(inbounds, base_ty, base_ptr, indices))
    }
    "phi" => {
      let ty = self.parse_type()
      let incoming : Array[PhiIncoming] = []
      while self.peek() is LBracket {
        ignore(self.advance())
        let val = self.parse_operand(fn_ctx, ty)
        ignore(self.skip_comma())
        let target_bb = match self.advance() {
          LocalId(bname) => fn_ctx.get_or_forward_block(bname)
          _ => bb
        }
        if self.peek() is RBracket {
          ignore(self.advance())
        }
        incoming.push({ val, bb: target_bb })
        ignore(self.skip_comma())
      }
      self.skip_metadata_tail()
      (ty, OpPhi(ty, incoming))
    }
    "icmp" => {
      let pred = match self.advance() {
        Ident(p) => p
        _ => "eq"
      }
      let ty = self.parse_type()
      let lhs = self.parse_operand(fn_ctx, ty)
      ignore(self.skip_comma())
      let rhs = self.parse_operand(fn_ctx, ty)
      self.skip_metadata_tail()
      (IntTy(1), OpICmp(pred, ty, lhs, rhs))
    }
    "fcmp" => {
      ignore(self.parse_flags_mask())
      let pred = match self.advance() {
        Ident(p) => p
        _ => "oeq"
      }
      let ty = self.parse_type()
      let lhs = self.parse_operand(fn_ctx, ty)
      ignore(self.skip_comma())
      let rhs = self.parse_operand(fn_ctx, ty)
      self.skip_metadata_tail()
      (IntTy(1), OpFCmp(pred, ty, lhs, rhs))
    }
    "select" => {
      ignore(self.parse_flags_mask())
      let cty = self.parse_type()
      let cond = self.parse_operand(fn_ctx, cty)
      ignore(self.skip_comma())
      let tty = self.parse_type()
      let tval = self.parse_operand(fn_ctx, tty)
      ignore(self.skip_comma())
      let fty = self.parse_type()
      let fval = self.parse_operand(fn_ctx, fty)
      self.skip_metadata_tail()
      (tty, OpSelect(tty, cond, tval, fval))
    }
    "extractvalue" => {
      let sty = self.parse_type()
      let sval = self.parse_operand(fn_ctx, sty)
      let idxs : Array[Int] = []
      while self.peek() is Comma && !(self.peek_at(1) is MetadataId(_)) {
        ignore(self.advance())
        match self.advance() {
          IntLit(n) => idxs.push(n.to_int())
          _ => ()
        }
      }
      self.skip_metadata_tail()
      (IntTy(64), OpExtractValue(sty, sval, idxs))
    }
    "insertvalue" => {
      let sty = self.parse_type()
      let sval = self.parse_operand(fn_ctx, sty)
      ignore(self.skip_comma())
      let ety = self.parse_type()
      let eval = self.parse_operand(fn_ctx, ety)
      let idxs : Array[Int] = []
      while self.peek() is Comma && !(self.peek_at(1) is MetadataId(_)) {
        ignore(self.advance())
        match self.advance() {
          IntLit(n) => idxs.push(n.to_int())
          _ => ()
        }
      }
      self.skip_metadata_tail()
      (sty, OpInsertValue(sty, sval, ety, eval, idxs))
    }
    "extractelement" => {
      let vty = self.parse_type()
      let vec = self.parse_operand(fn_ctx, vty)
      ignore(self.skip_comma())
      let ity = self.parse_type()
      let idx = self.parse_operand(fn_ctx, ity)
      self.skip_metadata_tail()
      (FloatTy, OpExtractElem(vty, vec, idx))
    }
    "insertelement" => {
      let vty = self.parse_type()
      let vec = self.parse_operand(fn_ctx, vty)
      ignore(self.skip_comma())
      let ety = self.parse_type()
      let val = self.parse_operand(fn_ctx, ety)
      ignore(self.skip_comma())
      let ity = self.parse_type()
      let idx = self.parse_operand(fn_ctx, ity)
      self.skip_metadata_tail()
      (vty, OpInsertElem(vty, vec, val, idx))
    }
    "shufflevector" => {
      let vty = self.parse_type()
      let v1 = self.parse_operand(fn_ctx, vty)
      ignore(self.skip_comma())
      let v2ty = self.parse_type()
      let v2 = self.parse_operand(fn_ctx, v2ty)
      ignore(self.skip_comma())
      let mty = self.parse_type()
      let mask = self.parse_operand(fn_ctx, mty)
      self.skip_metadata_tail()
      (vty, OpShuffleVec(vty, v1, v2, mask))
    }
    "call" => {
      ignore(self.skip_attrs())
      let ret_ty = self.parse_type()
      let callee = match self.advance() {
        GlobalId(g) => "@" + g
        LocalId(l) => "%" + l
        Ident(w) => w
        _ => "@unknown"
      }
      let call_args : Array[(LlvmType, Operand)] = []
      if self.peek() is LParen {
        ignore(self.advance())
        while !(self.peek() is RParen) && !(self.peek() is Eof) {
          let aty = self.parse_type()
          ignore(self.skip_attrs())
          let aval = self.parse_operand(fn_ctx, aty)
          call_args.push((aty, aval))
          ignore(self.skip_comma())
        }
        if self.peek() is RParen {
          ignore(self.advance())
        }
      }
      ignore(self.skip_attrs())
      self.skip_metadata_tail()
      (ret_ty, OpCall(is_tail, ret_ty, callee, call_args))
    }
    "br" => {
      let first_ty = self.parse_type()
      match first_ty {
        LabelTy => {
          let target = match self.advance() {
            LocalId(bname) => fn_ctx.get_or_forward_block(bname)
            _ => bb
          }
          link_cfg(bb, target)
          self.skip_metadata_tail()
          (VoidTy, OpBrUncond(target))
        }
        _ => {
          let cond = self.parse_operand(fn_ctx, first_ty)
          ignore(self.skip_comma())
          ignore(self.parse_type()) // label
          let tbb = match self.advance() {
            LocalId(bname) => fn_ctx.get_or_forward_block(bname)
            _ => bb
          }
          ignore(self.skip_comma())
          ignore(self.parse_type()) // label
          let fbb = match self.advance() {
            LocalId(bname) => fn_ctx.get_or_forward_block(bname)
            _ => bb
          }
          link_cfg(bb, tbb)
          link_cfg(bb, fbb)
          self.skip_metadata_tail()
          (VoidTy, OpBrCond(cond, tbb, fbb))
        }
      }
    }
    "switch" => {
      let sty = self.parse_type()
      let sval = self.parse_operand(fn_ctx, sty)
      ignore(self.skip_comma())
      ignore(self.parse_type()) // label
      let def_bb = match self.advance() {
        LocalId(bname) => fn_ctx.get_or_forward_block(bname)
        _ => bb
      }
      link_cfg(bb, def_bb)
      let cases : Array[SwitchCase] = []
      if self.peek() is LBracket {
        ignore(self.advance())
        while !(self.peek() is RBracket) && !(self.peek() is Eof) {
          let cty = self.parse_type()
          let cval = self.parse_operand(fn_ctx, cty)
          ignore(self.skip_comma())
          ignore(self.parse_type()) // label
          let cbb = match self.advance() {
            LocalId(bname) => fn_ctx.get_or_forward_block(bname)
            _ => def_bb
          }
          link_cfg(bb, cbb)
          cases.push({ ty: cty, val: cval, target: cbb })
        }
        if self.peek() is RBracket {
          ignore(self.advance())
        }
      }
      self.skip_metadata_tail()
      (VoidTy, OpSwitch(sty, sval, def_bb, cases))
    }
    "ret" => {
      let rty = self.parse_type()
      match rty {
        VoidTy => {
          self.skip_metadata_tail()
          (VoidTy, OpRetVoid)
        }
        _ => {
          let rval = self.parse_operand(fn_ctx, rty)
          self.skip_metadata_tail()
          (VoidTy, OpRetVal(rty, rval))
        }
      }
    }
    "unreachable" => {
      self.skip_metadata_tail()
      (VoidTy, OpUnreachable)
    }
    w if is_binop_name(w) => {
      let flags = self.parse_flags_mask()
      let ty = self.parse_type()
      let lhs = self.parse_operand(fn_ctx, ty)
      ignore(self.skip_comma())
      let rhs = self.parse_operand(fn_ctx, ty)
      self.skip_metadata_tail()
      (ty, OpBin(w, ty, lhs, rhs, flags))
    }
    w if is_cast_name(w) => {
      let from_ty = self.parse_type()
      let val = self.parse_operand(fn_ctx, from_ty)
      if self.peek() is Ident("to") {
        ignore(self.advance())
      }
      let to_ty = self.parse_type()
      self.skip_metadata_tail()
      (to_ty, OpCast(w, from_ty, val, to_ty))
    }
    _ => (VoidTy, OpUnreachable)
  }

  let result_ssa = match lhs_name {
    Some(name) => Some(fn_ctx.define_ssa(name, res_ty, bb.id))
    None => None
  }
  let uid = fn_ctx.next_instr_id
  fn_ctx.next_instr_id += 1
  { uid, result_ssa, op }
}

///|
fn LlParser::parse_function(
  self : LlParser,
  is_decl : Bool,
) -> LlvmFunction {
  ignore(self.skip_attrs())
  let ret_ty = self.parse_type()
  let fn_name = match self.advance() {
    GlobalId(name) => name
    _ => "anon"
  }
  let fn_ctx = LlvmFunction::new(fn_name, is_decl, ret_ty)
  if self.peek() is LParen {
    ignore(self.advance())
    let mut unnamed_idx = 0
    while !(self.peek() is RParen) && !(self.peek() is Eof) {
      if self.peek() is Ellipsis {
        fn_ctx.is_vararg = true
        ignore(self.advance())
        break
      }
      let pty = self.parse_type()
      let attrs = self.skip_attrs()
      let pname = match self.peek() {
        LocalId(n) => {
          ignore(self.advance())
          n
        }
        _ => {
          let n = unnamed_idx.to_string()
          unnamed_idx += 1
          n
        }
      }
      let ssa = fn_ctx.define_ssa(pname, pty, -1)
      fn_ctx.params.push({ ty: pty, ssa, attrs })
      ignore(self.skip_comma())
    }
    if self.peek() is RParen {
      ignore(self.advance())
    }
  }
  ignore(self.skip_attrs())

  if !is_decl && self.peek() is LBrace {
    ignore(self.advance())
    let mut cur_bb : BasicBlock? = None
    while !(self.peek() is RBrace) && !(self.peek() is Eof) {
      match self.peek() {
        LabelDef(bname) => {
          ignore(self.advance())
          cur_bb = Some(fn_ctx.define_block(bname))
        }
        _ => {
          let bb = match cur_bb {
            Some(b) => b
            None => {
              let entry = fn_ctx.define_block("entry")
              cur_bb = Some(entry)
              entry
            }
          }
          let ins = self.parse_instruction(fn_ctx, bb)
          bb.instrs.push(ins)
        }
      }
    }
    if self.peek() is RBrace {
      ignore(self.advance())
    }
  }
  fn_ctx
}

///|
pub fn parse_llvm_module(src : String) -> LlvmModule {
  let toks = lex_llvm_ir(src)
  let p = LlParser::new(toks)
  let mod : LlvmModule = {
    source_filename: "",
    datalayout: "",
    triple: "",
    type_defs: [],
    globals: [],
    functions: [],
  }

  while !(p.peek() is Eof) {
    match p.peek() {
      Ident("source_filename") => {
        ignore(p.advance())
        if p.peek() is Eq {
          ignore(p.advance())
        }
        if p.advance() is StrLit(s) {
          mod.source_filename = s
        }
      }
      Ident("target") => {
        ignore(p.advance())
        let kind = match p.advance() {
          Ident(k) => k
          _ => ""
        }
        if p.peek() is Eq {
          ignore(p.advance())
        }
        if p.advance() is StrLit(s) {
          if kind == "datalayout" {
            mod.datalayout = s
          } else if kind == "triple" {
            mod.triple = s
          }
        }
      }
      LocalId(tname) => {
        ignore(p.advance())
        if p.peek() is Eq {
          ignore(p.advance())
        }
        if p.peek() is Ident("type") {
          ignore(p.advance())
          let ty = p.parse_type()
          mod.type_defs.push({ name: tname, ty })
        }
      }
      GlobalId(gname) => {
        ignore(p.advance())
        if p.peek() is Eq {
          ignore(p.advance())
        }
        ignore(p.skip_attrs())
        let mut is_const = false
        if p.peek() is Ident("constant") {
          is_const = true
          ignore(p.advance())
        } else if p.peek() is Ident("global") {
          ignore(p.advance())
        }
        let gty = p.parse_type()
        let dummy_fn = LlvmFunction::new("__global", true, VoidTy)
        let init_op = if !(p.peek() is Comma) &&
                         !(p.peek() is GlobalId(_)) &&
                         !(p.peek() is Ident("define")) &&
                         !(p.peek() is Ident("declare")) &&
                         !(p.peek() is Eof) {
          Some(p.parse_operand(dummy_fn, gty))
        } else {
          None
        }
        let align = p.parse_align_opt()
        mod.globals.push({ name: gname, is_const, ty: gty, init_val: init_op, align })
      }
      Ident("define") => {
        ignore(p.advance())
        mod.functions.push(p.parse_function(false))
      }
      Ident("declare") => {
        ignore(p.advance())
        mod.functions.push(p.parse_function(true))
      }
      AttrGroup(_) | MetadataId(_) => {
        ignore(p.advance())
        if p.peek() is Eq {
          ignore(p.advance())
        }
        if p.peek() is LBrace {
          let mut d = 1
          ignore(p.advance())
          while d > 0 && !(p.peek() is Eof) {
            match p.advance() {
              LBrace => d += 1
              RBrace => d -= 1
              _ => ()
            }
          }
        }
      }
      _ => ignore(p.advance())
    }
  }
  mod
}
