{.push checks: off.}

# Deterministic LALR(1) shift-reduce driver with semantic-value stack,
# typed symbol table checking, AST construction, and panic-mode error recovery.

import grammar
import lalr_gen
import lexer

const
  MAX_STACK* = 256
  MAX_AST*   = 2048
  MAX_SYMS*  = 128

  TY_UNKNOWN* = 0'u8
  TY_INT*     = 1'u8
  TY_BOOL*    = 2'u8
  TY_ERROR*   = 3'u8

type
  SemVal* = object
    ty*: uint8
    val*: int32
    nodeId*: int32
    hash*: uint64

  StackFrame* = object
    state*: uint16
    sem*: SemVal

  AstNode* = object
    prod*: uint16
    ty*: uint8
    aux*: int32
    c0*: int32
    c1*: int32
    c2*: int32

  SymEntry* = object
    identHash*: uint32
    ty*: uint8
    val*: int32

  ParseResult* = object
    accepted*: bool
    numShifts*: uint32
    numReduces*: uint32
    numErrors*: uint32
    numRecovered*: uint32
    typeErrors*: uint32
    astCount*: uint32
    semHash*: uint64

var
  gStack*: array[MAX_STACK, StackFrame]
  gSp*: int32 = 0

  gAst*: array[MAX_AST, AstNode]
  gAstLen*: int32 = 0

  gSyms*: array[MAX_SYMS, SymEntry]
  gNumSyms*: int32 = 0

proc mix64(h: uint64, v: uint64): uint64 {.inline.} =
  var x = h xor v
  x *= 0x9e3779b97f4a7c15'u64
  x = x xor (x shr 30)
  x *= 0xbf58476d1ce4e5b9'u64
  x xor (x shr 27)

proc lookupSym(identHash: uint32): int32 =
  for i in 0 ..< gNumSyms:
    if gSyms[i].identHash == identHash:
      return int32(i)
  return -1

proc declareSym(identHash: uint32, ty: uint8, val: int32) =
  let existing = lookupSym(identHash)
  if existing >= 0:
    gSyms[existing].ty = ty
    gSyms[existing].val = val
  elif gNumSyms < MAX_SYMS:
    gSyms[gNumSyms] = SymEntry(identHash: identHash, ty: ty, val: val)
    gNumSyms += 1

proc allocAst(prod: uint16, ty: uint8, aux, c0, c1, c2: int32): int32 =
  if gAstLen >= MAX_AST:
    return -1
  let id = gAstLen
  gAstLen += 1
  gAst[id] = AstNode(prod: prod, ty: ty, aux: aux, c0: c0, c1: c1, c2: c2)
  return id

proc applySemanticReduce(prod: int, rhs: ptr UncheckedArray[StackFrame], rlen: int, res: var ParseResult): SemVal =
  var sv = SemVal(ty: TY_UNKNOWN, val: 0'i32, nodeId: -1'i32, hash: 14695981039346656037'u64)
  sv.hash = mix64(sv.hash, uint64(prod))
  for i in 0 ..< rlen:
    sv.hash = mix64(sv.hash, rhs[i].sem.hash)

  case prod
  of 10: # Stmt -> error ;
    res.numRecovered += 1
    sv.nodeId = allocAst(uint16(prod), TY_ERROR, 0, -1, -1, -1)
  of 11: # DeclStmt -> let ident : Type = Expr ;
    let idHash = uint32(rhs[1].sem.val)
    let declTy = rhs[3].sem.ty
    let exprTy = rhs[5].sem.ty
    if declTy != exprTy and exprTy != TY_UNKNOWN and exprTy != TY_ERROR:
      res.typeErrors += 1
    declareSym(idHash, declTy, rhs[5].sem.val)
    sv.ty = declTy
    sv.val = rhs[5].sem.val
    sv.nodeId = allocAst(uint16(prod), declTy, int32(idHash), rhs[5].sem.nodeId, -1, -1)
  of 12: # AssignStmt -> ident = Expr ;
    let idHash = uint32(rhs[0].sem.val)
    let idx = lookupSym(idHash)
    if idx < 0:
      res.typeErrors += 1
    else:
      if gSyms[idx].ty != rhs[2].sem.ty and rhs[2].sem.ty != TY_UNKNOWN and rhs[2].sem.ty != TY_ERROR:
        res.typeErrors += 1
      gSyms[idx].val = rhs[2].sem.val
      sv.ty = gSyms[idx].ty
    sv.val = rhs[2].sem.val
    sv.nodeId = allocAst(uint16(prod), sv.ty, int32(idHash), rhs[2].sem.nodeId, -1, -1)
  of 14: # Type -> int
    sv.ty = TY_INT
    sv.nodeId = allocAst(uint16(prod), TY_INT, 0, -1, -1, -1)
  of 15: # Type -> bool
    sv.ty = TY_BOOL
    sv.nodeId = allocAst(uint16(prod), TY_BOOL, 0, -1, -1, -1)
  of 16, 18, 20, 22, 24, 27, 31: # Pass-through expression nonterminals
    sv.ty = rhs[0].sem.ty
    sv.val = rhs[0].sem.val
    sv.nodeId = rhs[0].sem.nodeId
  of 17: # OrExpr || AndExpr
    if rhs[0].sem.ty != TY_BOOL or rhs[2].sem.ty != TY_BOOL:
      res.typeErrors += 1
    sv.ty = TY_BOOL
    sv.val = if (rhs[0].sem.val != 0) or (rhs[2].sem.val != 0): 1'i32 else: 0'i32
    sv.nodeId = allocAst(uint16(prod), TY_BOOL, sv.val, rhs[0].sem.nodeId, rhs[2].sem.nodeId, -1)
  of 19: # AndExpr && EqExpr
    if rhs[0].sem.ty != TY_BOOL or rhs[2].sem.ty != TY_BOOL:
      res.typeErrors += 1
    sv.ty = TY_BOOL
    sv.val = if (rhs[0].sem.val != 0) and (rhs[2].sem.val != 0): 1'i32 else: 0'i32
    sv.nodeId = allocAst(uint16(prod), TY_BOOL, sv.val, rhs[0].sem.nodeId, rhs[2].sem.nodeId, -1)
  of 21: # EqExpr == RelExpr
    if rhs[0].sem.ty != rhs[2].sem.ty:
      res.typeErrors += 1
    sv.ty = TY_BOOL
    sv.val = if rhs[0].sem.val == rhs[2].sem.val: 1'i32 else: 0'i32
    sv.nodeId = allocAst(uint16(prod), TY_BOOL, sv.val, rhs[0].sem.nodeId, rhs[2].sem.nodeId, -1)
  of 23: # RelExpr < AddExpr
    if rhs[0].sem.ty != TY_INT or rhs[2].sem.ty != TY_INT:
      res.typeErrors += 1
    sv.ty = TY_BOOL
    sv.val = if rhs[0].sem.val < rhs[2].sem.val: 1'i32 else: 0'i32
    sv.nodeId = allocAst(uint16(prod), TY_BOOL, sv.val, rhs[0].sem.nodeId, rhs[2].sem.nodeId, -1)
  of 25: # AddExpr + MulExpr
    if rhs[0].sem.ty != TY_INT or rhs[2].sem.ty != TY_INT:
      res.typeErrors += 1
    sv.ty = TY_INT
    sv.val = rhs[0].sem.val +% rhs[2].sem.val
    sv.nodeId = allocAst(uint16(prod), TY_INT, sv.val, rhs[0].sem.nodeId, rhs[2].sem.nodeId, -1)
  of 26: # AddExpr - MulExpr
    if rhs[0].sem.ty != TY_INT or rhs[2].sem.ty != TY_INT:
      res.typeErrors += 1
    sv.ty = TY_INT
    sv.val = rhs[0].sem.val -% rhs[2].sem.val
    sv.nodeId = allocAst(uint16(prod), TY_INT, sv.val, rhs[0].sem.nodeId, rhs[2].sem.nodeId, -1)
  of 28: # MulExpr * Primary
    if rhs[0].sem.ty != TY_INT or rhs[2].sem.ty != TY_INT:
      res.typeErrors += 1
    sv.ty = TY_INT
    sv.val = rhs[0].sem.val *% rhs[2].sem.val
    sv.nodeId = allocAst(uint16(prod), TY_INT, sv.val, rhs[0].sem.nodeId, rhs[2].sem.nodeId, -1)
  of 29: # MulExpr / Primary
    if rhs[0].sem.ty != TY_INT or rhs[2].sem.ty != TY_INT:
      res.typeErrors += 1
    sv.ty = TY_INT
    sv.val = if rhs[2].sem.val != 0: rhs[0].sem.val div rhs[2].sem.val else: 0'i32
    sv.nodeId = allocAst(uint16(prod), TY_INT, sv.val, rhs[0].sem.nodeId, rhs[2].sem.nodeId, -1)
  of 30: # MulExpr % Primary
    if rhs[0].sem.ty != TY_INT or rhs[2].sem.ty != TY_INT:
      res.typeErrors += 1
    sv.ty = TY_INT
    sv.val = if rhs[2].sem.val != 0: rhs[0].sem.val mod rhs[2].sem.val else: 0'i32
    sv.nodeId = allocAst(uint16(prod), TY_INT, sv.val, rhs[0].sem.nodeId, rhs[2].sem.nodeId, -1)
  of 32: # - Primary
    if rhs[1].sem.ty != TY_INT:
      res.typeErrors += 1
    sv.ty = TY_INT
    sv.val = 0'i32 -% rhs[1].sem.val
    sv.nodeId = allocAst(uint16(prod), TY_INT, sv.val, rhs[1].sem.nodeId, -1, -1)
  of 33: # ! Primary
    if rhs[1].sem.ty != TY_BOOL:
      res.typeErrors += 1
    sv.ty = TY_BOOL
    sv.val = if rhs[1].sem.val == 0: 1'i32 else: 0'i32
    sv.nodeId = allocAst(uint16(prod), TY_BOOL, sv.val, rhs[1].sem.nodeId, -1, -1)
  of 34: # ( Expr )
    sv.ty = rhs[1].sem.ty
    sv.val = rhs[1].sem.val
    sv.nodeId = rhs[1].sem.nodeId
  of 35: # ident
    let idx = lookupSym(uint32(rhs[0].sem.val))
    if idx >= 0:
      sv.ty = gSyms[idx].ty
      sv.val = gSyms[idx].val
    else:
      sv.ty = TY_INT
      sv.val = 0'i32
    sv.nodeId = allocAst(uint16(prod), sv.ty, rhs[0].sem.val, -1, -1, -1)
  of 36: # int_lit
    sv.ty = TY_INT
    sv.val = rhs[0].sem.val
    sv.nodeId = allocAst(uint16(prod), TY_INT, sv.val, -1, -1, -1)
  of 37: # true
    sv.ty = TY_BOOL
    sv.val = 1'i32
    sv.nodeId = allocAst(uint16(prod), TY_BOOL, 1, -1, -1, -1)
  of 38: # false
    sv.ty = TY_BOOL
    sv.val = 0'i32
    sv.nodeId = allocAst(uint16(prod), TY_BOOL, 0, -1, -1, -1)
  else:
    let c0 = if rlen > 0: rhs[0].sem.nodeId else: -1'i32
    let c1 = if rlen > 1: rhs[1].sem.nodeId else: -1'i32
    let c2 = if rlen > 2: rhs[2].sem.nodeId else: -1'i32
    sv.nodeId = allocAst(uint16(prod), TY_UNKNOWN, int32(rlen), c0, c1, c2)

  sv.hash = mix64(sv.hash, uint64(uint32(sv.val)))
  sv.hash = mix64(sv.hash, uint64(sv.ty))
  return sv

proc parseTokens*(): ParseResult =
  gSp = 1
  gStack[0] = StackFrame(state: 0'u16, sem: SemVal(ty: TY_UNKNOWN, val: 0, nodeId: -1, hash: 0))
  gAstLen = 0
  gNumSyms = 0

  var res = ParseResult(
    accepted: false, numShifts: 0, numReduces: 0,
    numErrors: 0, numRecovered: 0, typeErrors: 0,
    astCount: 0, semHash: 14695981039346656037'u64
  )

  var ip = 0'i32
  var steps = 0'i32
  let maxSteps = gNumTokens * 16 + 256

  while ip < gNumTokens and steps < maxSteps:
    steps += 1
    let topState = int(gStack[gSp - 1].state)
    let tok = gTokens[ip]
    let act = gAction[topState][tok.kind]

    if act.kind == ACT_SHIFT:
      if gSp >= MAX_STACK:
        break
      var sv = SemVal(ty: TY_UNKNOWN, val: tok.val, nodeId: -1, hash: uint64(tok.kind) * 0x9e3779b97f4a7c15'u64)
      if tok.kind == T_IDENT:
        sv.val = cast[int32](tok.identHash)
        sv.hash = mix64(sv.hash, uint64(tok.identHash))
      else:
        sv.hash = mix64(sv.hash, uint64(uint32(tok.val)))
      gStack[gSp] = StackFrame(state: act.val, sem: sv)
      gSp += 1
      res.numShifts += 1
      ip += 1
    elif act.kind == ACT_REDUCE:
      let p = int(act.val)
      let rlen = int(gProds[p].rhsLen)
      let lhs = gProds[p].lhs
      let baseIdx = gSp - int32(rlen)
      if baseIdx < 1:
        break
      let rhsPtr = cast[ptr UncheckedArray[StackFrame]](addr gStack[baseIdx])
      let sv = applySemanticReduce(p, rhsPtr, rlen, res)
      gSp = baseIdx
      let gotoBase = int(gStack[gSp - 1].state)
      let nextState = gGoto[gotoBase][lhs]
      if nextState < 0:
        break
      gStack[gSp] = StackFrame(state: uint16(nextState), sem: sv)
      gSp += 1
      res.numReduces += 1
    elif act.kind == ACT_ACCEPT:
      res.accepted = true
      if gSp >= 2:
        res.semHash = mix64(res.semHash, gStack[1].sem.hash)
      break
    else:
      # Panic-mode error recovery:
      # 1. Pop parser stack until a state can shift T_ERROR
      # 2. Shift T_ERROR, then skip input tokens until a sync token is valid
      #    (typically SEMI or RBRACE or EOF)
      res.numErrors += 1
      var recovered = false
      while gSp > 0:
        let s = int(gStack[gSp - 1].state)
        let errAct = gAction[s][T_ERROR]
        if errAct.kind == ACT_SHIFT:
          gStack[gSp] = StackFrame(
            state: errAct.val,
            sem: SemVal(ty: TY_ERROR, val: int32(tok.line), nodeId: -1, hash: uint64(tok.kind))
          )
          gSp += 1
          recovered = true
          break
        gSp -= 1

      if not recovered:
        # Reset to state 0 and skip until next statement boundary
        gSp = 1
        gStack[0] = StackFrame(state: 0'u16, sem: SemVal(ty: TY_UNKNOWN, val: 0, nodeId: -1, hash: 0))
        while ip < gNumTokens and gTokens[ip].kind != T_SEMI and gTokens[ip].kind != T_RBRACE and gTokens[ip].kind != T_EOF:
          ip += 1
        if ip < gNumTokens and gTokens[ip].kind != T_EOF:
          ip += 1
      else:
        let errState = int(gStack[gSp - 1].state)
        while ip < gNumTokens:
          let lk = gTokens[ip].kind
          if gAction[errState][lk].kind != ACT_ERR:
            break
          if lk == T_EOF:
            break
          ip += 1

  res.astCount = uint32(gAstLen)
  for i in 0 ..< gAstLen:
    res.semHash = mix64(res.semHash, uint64(gAst[i].prod) or (uint64(uint32(gAst[i].aux)) shl 16))
  return res
