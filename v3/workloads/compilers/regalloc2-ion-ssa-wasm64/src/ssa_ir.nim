const
  MAX_BLOCKS* = 16
  MAX_INSTS* = 192
  MAX_VREGS* = 96
  MAX_PREGS* = 8
  MAX_CALLER_SAVED* = 2
  MAX_PARAMS_PER_BLOCK* = 6
  MAX_EDGE_ARGS* = 6

type
  InstOp* = enum
    opConst
    opArg
    opAdd
    opSub
    opMul
    opXor
    opShl
    opCmpLt
    opCallClobber
    opJump
    opBranch
    opRet

  ConstraintKind* = enum
    ckAnyReg
    ckFixedReg
    ckReuseDef

  OperandConstraint* = object
    kind*: ConstraintKind
    fixedReg*: int8
    reuseIdx*: int8

  Inst* = object
    op*: InstOp
    hasDef*: bool
    defVreg*: int16
    defConstraint*: OperandConstraint
    numUses*: int8
    uses*: array[3, int16]
    useConstraints*: array[3, OperandConstraint]
    imm*: int32
    target0*: int16
    target1*: int16
    numBranchArgs0*: int8
    branchArgs0*: array[MAX_EDGE_ARGS, int16]
    numBranchArgs1*: int8
    branchArgs1*: array[MAX_EDGE_ARGS, int16]

  Block* = object
    id*: int16
    instStart*: int16
    instEnd*: int16
    numParams*: int8
    params*: array[MAX_PARAMS_PER_BLOCK, int16]
    numPreds*: int8
    preds*: array[4, int16]
    numSuccs*: int8
    succs*: array[2, int16]
    loopDepth*: uint8

  SsaFunc* = object
    numBlocks*: int16
    numInsts*: int16
    numVregs*: int16
    numPRegs*: int8
    numArgs*: int8
    blocks*: array[MAX_BLOCKS, Block]
    insts*: array[MAX_INSTS, Inst]
    rpo*: array[MAX_BLOCKS, int16]
    rpoLen*: int16

proc clearFunc*(fn: var SsaFunc, numPRegs: int8, numArgs: int8) =
  fn.numBlocks = 0
  fn.numInsts = 0
  fn.numVregs = 0
  fn.numPRegs = numPRegs
  fn.numArgs = numArgs
  fn.rpoLen = 0
  for b in 0..<MAX_BLOCKS:
    fn.blocks[b].id = int16(b)
    fn.blocks[b].instStart = 0
    fn.blocks[b].instEnd = 0
    fn.blocks[b].numParams = 0
    fn.blocks[b].numPreds = 0
    fn.blocks[b].numSuccs = 0
    fn.blocks[b].loopDepth = 0

proc newVreg*(fn: var SsaFunc): int16 =
  result = fn.numVregs
  fn.numVregs += 1

proc addBlock*(fn: var SsaFunc, depth: uint8 = 0): int16 =
  result = fn.numBlocks
  fn.blocks[result].id = result
  fn.blocks[result].instStart = fn.numInsts
  fn.blocks[result].instEnd = fn.numInsts
  fn.blocks[result].loopDepth = depth
  fn.numBlocks += 1

proc addBlockParam*(fn: var SsaFunc, bb: int16): int16 =
  let v = fn.newVreg()
  let idx = fn.blocks[bb].numParams
  fn.blocks[bb].params[idx] = v
  fn.blocks[bb].numParams += 1
  return v

proc addInst*(fn: var SsaFunc, bb: int16, inst: Inst): int16 =
  let idx = fn.numInsts
  fn.insts[idx] = inst
  fn.numInsts += 1
  if fn.blocks[bb].instStart == fn.blocks[bb].instEnd:
    fn.blocks[bb].instStart = idx
  fn.blocks[bb].instEnd = idx + 1
  return idx

proc emitConst*(fn: var SsaFunc, bb: int16, val: int32): int16 =
  let d = fn.newVreg()
  var ins: Inst
  ins.op = opConst
  ins.hasDef = true
  ins.defVreg = d
  ins.defConstraint = OperandConstraint(kind: ckAnyReg)
  ins.imm = val
  discard fn.addInst(bb, ins)
  return d

proc emitArg*(fn: var SsaFunc, bb: int16, argIdx: int32): int16 =
  let d = fn.newVreg()
  var ins: Inst
  ins.op = opArg
  ins.hasDef = true
  ins.defVreg = d
  ins.defConstraint = OperandConstraint(kind: ckAnyReg)
  ins.imm = argIdx
  discard fn.addInst(bb, ins)
  return d

proc emitBin*(fn: var SsaFunc, bb: int16, op: InstOp, a, b: int16, reuseLhs: bool = false): int16 =
  let d = fn.newVreg()
  var ins: Inst
  ins.op = op
  ins.hasDef = true
  ins.defVreg = d
  ins.defConstraint = if reuseLhs: OperandConstraint(kind: ckReuseDef, reuseIdx: 0)
                      else: OperandConstraint(kind: ckAnyReg)
  ins.numUses = 2
  ins.uses[0] = a
  ins.uses[1] = b
  ins.useConstraints[0] = OperandConstraint(kind: ckAnyReg)
  ins.useConstraints[1] = OperandConstraint(kind: ckAnyReg)
  discard fn.addInst(bb, ins)
  return d

proc emitCallClobber*(fn: var SsaFunc, bb: int16, a, b: int16): int16 =
  let d = fn.newVreg()
  var ins: Inst
  ins.op = opCallClobber
  ins.hasDef = true
  ins.defVreg = d
  ins.defConstraint = OperandConstraint(kind: ckFixedReg, fixedReg: 0)
  ins.numUses = 2
  ins.uses[0] = a
  ins.uses[1] = b
  ins.useConstraints[0] = OperandConstraint(kind: ckFixedReg, fixedReg: 0)
  ins.useConstraints[1] = OperandConstraint(kind: ckFixedReg, fixedReg: 1)
  discard fn.addInst(bb, ins)
  return d

proc emitJump*(fn: var SsaFunc, bb: int16, target: int16, args: openArray[int16]) =
  var ins: Inst
  ins.op = opJump
  ins.hasDef = false
  ins.target0 = target
  ins.numBranchArgs0 = int8(args.len)
  for i in 0..<args.len:
    ins.branchArgs0[i] = args[i]
  discard fn.addInst(bb, ins)
  let sIdx = fn.blocks[bb].numSuccs
  fn.blocks[bb].succs[sIdx] = target
  fn.blocks[bb].numSuccs += 1
  let pIdx = fn.blocks[target].numPreds
  fn.blocks[target].preds[pIdx] = bb
  fn.blocks[target].numPreds += 1

proc emitBranch*(fn: var SsaFunc, bb: int16, cond: int16,
                 tTarget: int16, tArgs: openArray[int16],
                 fTarget: int16, fArgs: openArray[int16]) =
  var ins: Inst
  ins.op = opBranch
  ins.hasDef = false
  ins.numUses = 1
  ins.uses[0] = cond
  ins.useConstraints[0] = OperandConstraint(kind: ckAnyReg)
  ins.target0 = tTarget
  ins.numBranchArgs0 = int8(tArgs.len)
  for i in 0..<tArgs.len:
    ins.branchArgs0[i] = tArgs[i]
  ins.target1 = fTarget
  ins.numBranchArgs1 = int8(fArgs.len)
  for i in 0..<fArgs.len:
    ins.branchArgs1[i] = fArgs[i]
  discard fn.addInst(bb, ins)
  fn.blocks[bb].succs[0] = tTarget
  fn.blocks[bb].succs[1] = fTarget
  fn.blocks[bb].numSuccs = 2
  fn.blocks[tTarget].preds[fn.blocks[tTarget].numPreds] = bb
  fn.blocks[tTarget].numPreds += 1
  fn.blocks[fTarget].preds[fn.blocks[fTarget].numPreds] = bb
  fn.blocks[fTarget].numPreds += 1

proc emitRet*(fn: var SsaFunc, bb: int16, val: int16) =
  var ins: Inst
  ins.op = opRet
  ins.hasDef = false
  ins.numUses = 1
  ins.uses[0] = val
  ins.useConstraints[0] = OperandConstraint(kind: ckFixedReg, fixedReg: 0)
  discard fn.addInst(bb, ins)
