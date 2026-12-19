const
  MAX_VARS* = 8
  MAX_REGS* = 16
  MAX_EXPR_NODES* = 2048
  MAX_PATH_CONDS* = 32

type
  SymKind* = enum
    skConst, skVar, skAdd, skSub, skMul, skAnd, skShl,
    skEq, skNe, skLt, skLe, skGt, skGe, skNot

  SymNode* = object
    kind*: SymKind
    lhs*: int32
    rhs*: int32
    val*: int32

  SymPool* = object
    nodes*: array[MAX_EXPR_NODES, SymNode]
    count*: int32

  ProgOp* = enum
    opConst, opSymInput, opCopy,
    opAdd, opSub, opMul, opAnd, opShl,
    opCmpEq, opCmpNe, opCmpLt, opCmpLe,
    opBrIf, opJump, opAssert, opPanic, opHalt

  ProgInst* = object
    op*: ProgOp
    dst*: int32
    a*: int32
    b*: int32
    imm*: int32

  TargetProg* = object
    insts*: array[64, ProgInst]
    len*: int32
    numInputs*: int32

proc resetPool*(p: var SymPool) =
  p.count = 0

proc allocNode(p: var SymPool, k: SymKind, l, r, v: int32): int32 =
  if p.count >= MAX_EXPR_NODES:
    return 0
  let id = p.count
  p.nodes[id] = SymNode(kind: k, lhs: l, rhs: r, val: v)
  p.count += 1
  result = id

proc mkConst*(p: var SymPool, v: int32): int32 =
  allocNode(p, skConst, -1, -1, v)

proc mkVar*(p: var SymPool, idx: int32): int32 =
  allocNode(p, skVar, -1, -1, idx)

proc mkBin*(p: var SymPool, k: SymKind, l, r: int32): int32 =
  let nl = p.nodes[l]
  let nr = p.nodes[r]
  if nl.kind == skConst and nr.kind == skConst:
    case k
    of skAdd: return p.mkConst(nl.val + nr.val)
    of skSub: return p.mkConst(nl.val - nr.val)
    of skMul: return p.mkConst(nl.val * nr.val)
    of skAnd: return p.mkConst(nl.val and nr.val)
    of skShl: return p.mkConst(nl.val shl (nr.val and 15))
    of skEq:  return p.mkConst(if nl.val == nr.val: 1 else: 0)
    of skNe:  return p.mkConst(if nl.val != nr.val: 1 else: 0)
    of skLt:  return p.mkConst(if nl.val < nr.val: 1 else: 0)
    of skLe:  return p.mkConst(if nl.val <= nr.val: 1 else: 0)
    of skGt:  return p.mkConst(if nl.val > nr.val: 1 else: 0)
    of skGe:  return p.mkConst(if nl.val >= nr.val: 1 else: 0)
    else: discard
  if k == skAdd and nr.kind == skConst and nr.val == 0: return l
  if k == skAdd and nl.kind == skConst and nl.val == 0: return r
  if k == skSub and nr.kind == skConst and nr.val == 0: return l
  if k == skSub and l == r: return p.mkConst(0)
  if k == skMul and ((nr.kind == skConst and nr.val == 0) or (nl.kind == skConst and nl.val == 0)):
    return p.mkConst(0)
  if k == skMul and nr.kind == skConst and nr.val == 1: return l
  if k == skMul and nl.kind == skConst and nl.val == 1: return r
  allocNode(p, k, l, r, 0)

proc mkNegate*(p: var SymPool, id: int32): int32 =
  let n = p.nodes[id]
  case n.kind
  of skConst: p.mkConst(if n.val == 0: 1 else: 0)
  of skEq: allocNode(p, skNe, n.lhs, n.rhs, 0)
  of skNe: allocNode(p, skEq, n.lhs, n.rhs, 0)
  of skLt: allocNode(p, skGe, n.lhs, n.rhs, 0)
  of skLe: allocNode(p, skGt, n.lhs, n.rhs, 0)
  of skGt: allocNode(p, skLe, n.lhs, n.rhs, 0)
  of skGe: allocNode(p, skLt, n.lhs, n.rhs, 0)
  of skNot: n.lhs
  else: allocNode(p, skNot, id, -1, 0)

proc evalConcreteExpr*(p: SymPool, id: int32, vars: array[MAX_VARS, int32]): int32 =
  let n = p.nodes[id]
  case n.kind
  of skConst: n.val
  of skVar: vars[n.val]
  of skAdd: evalConcreteExpr(p, n.lhs, vars) + evalConcreteExpr(p, n.rhs, vars)
  of skSub: evalConcreteExpr(p, n.lhs, vars) - evalConcreteExpr(p, n.rhs, vars)
  of skMul: evalConcreteExpr(p, n.lhs, vars) * evalConcreteExpr(p, n.rhs, vars)
  of skAnd: evalConcreteExpr(p, n.lhs, vars) and evalConcreteExpr(p, n.rhs, vars)
  of skShl: evalConcreteExpr(p, n.lhs, vars) shl (evalConcreteExpr(p, n.rhs, vars) and 15)
  of skEq:  (if evalConcreteExpr(p, n.lhs, vars) == evalConcreteExpr(p, n.rhs, vars): 1 else: 0)
  of skNe:  (if evalConcreteExpr(p, n.lhs, vars) != evalConcreteExpr(p, n.rhs, vars): 1 else: 0)
  of skLt:  (if evalConcreteExpr(p, n.lhs, vars) < evalConcreteExpr(p, n.rhs, vars): 1 else: 0)
  of skLe:  (if evalConcreteExpr(p, n.lhs, vars) <= evalConcreteExpr(p, n.rhs, vars): 1 else: 0)
  of skGt:  (if evalConcreteExpr(p, n.lhs, vars) > evalConcreteExpr(p, n.rhs, vars): 1 else: 0)
  of skGe:  (if evalConcreteExpr(p, n.lhs, vars) >= evalConcreteExpr(p, n.rhs, vars): 1 else: 0)
  of skNot: (if evalConcreteExpr(p, n.lhs, vars) == 0: 1 else: 0)

proc runConcrete*(prog: TargetProg, inputs: array[MAX_VARS, int32]): tuple[panicked: bool, code: int32] =
  var regs: array[MAX_REGS, int32]
  var pc: int32 = 0
  var steps = 0
  while pc >= 0 and pc < prog.len and steps < 128:
    steps += 1
    let ins = prog.insts[pc]
    case ins.op
    of opConst: regs[ins.dst] = ins.imm; pc += 1
    of opSymInput: regs[ins.dst] = inputs[ins.a]; pc += 1
    of opCopy: regs[ins.dst] = regs[ins.a]; pc += 1
    of opAdd: regs[ins.dst] = regs[ins.a] + regs[ins.b]; pc += 1
    of opSub: regs[ins.dst] = regs[ins.a] - regs[ins.b]; pc += 1
    of opMul: regs[ins.dst] = regs[ins.a] * regs[ins.b]; pc += 1
    of opAnd: regs[ins.dst] = regs[ins.a] and regs[ins.b]; pc += 1
    of opShl: regs[ins.dst] = regs[ins.a] shl (regs[ins.b] and 15); pc += 1
    of opCmpEq: regs[ins.dst] = (if regs[ins.a] == regs[ins.b]: 1'i32 else: 0'i32); pc += 1
    of opCmpNe: regs[ins.dst] = (if regs[ins.a] != regs[ins.b]: 1'i32 else: 0'i32); pc += 1
    of opCmpLt: regs[ins.dst] = (if regs[ins.a] < regs[ins.b]: 1'i32 else: 0'i32); pc += 1
    of opCmpLe: regs[ins.dst] = (if regs[ins.a] <= regs[ins.b]: 1'i32 else: 0'i32); pc += 1
    of opBrIf:
      if regs[ins.a] != 0: pc = ins.imm else: pc += 1
    of opJump: pc = ins.imm
    of opAssert:
      if regs[ins.a] == 0:
        return (true, ins.imm)
      pc += 1
    of opPanic:
      return (true, ins.imm)
    of opHalt:
      return (false, 0)
  (false, 0)
