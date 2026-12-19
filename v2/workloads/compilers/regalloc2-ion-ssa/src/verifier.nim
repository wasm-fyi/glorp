import ssa_ir, liveness, bundles, ion_alloc, move_resolver

proc wAdd(a, b: int32): int32 {.inline.} = cast[int32](cast[uint32](a) + cast[uint32](b))
proc wSub(a, b: int32): int32 {.inline.} = cast[int32](cast[uint32](a) - cast[uint32](b))
proc wMul(a, b: int32): int32 {.inline.} = cast[int32](cast[uint32](a) * cast[uint32](b))

proc execVirtualSsa*(fn: SsaFunc, args: openArray[int32]): (int32, bool) =
  var vregs: array[MAX_VREGS, int32]
  var bb = 0'i16
  var steps = 0

  while steps < 2048:
    steps += 1
    let blk = fn.blocks[bb]
    for iIdx in int(blk.instStart)..<int(blk.instEnd):
      let ins = fn.insts[iIdx]
      case ins.op
      of opConst:
        vregs[ins.defVreg] = ins.imm
      of opArg:
        vregs[ins.defVreg] = args[ins.imm]
      of opAdd:
        vregs[ins.defVreg] = wAdd(vregs[ins.uses[0]], vregs[ins.uses[1]])
      of opSub:
        vregs[ins.defVreg] = wSub(vregs[ins.uses[0]], vregs[ins.uses[1]])
      of opMul:
        vregs[ins.defVreg] = wMul(vregs[ins.uses[0]], vregs[ins.uses[1]])
      of opXor:
        vregs[ins.defVreg] = vregs[ins.uses[0]] xor vregs[ins.uses[1]]
      of opShl:
        vregs[ins.defVreg] = cast[int32](cast[uint32](vregs[ins.uses[0]]) shl (vregs[ins.uses[1]] and 31))
      of opCmpLt:
        vregs[ins.defVreg] = if vregs[ins.uses[0]] < vregs[ins.uses[1]]: 1'i32 else: 0'i32
      of opCallClobber:
        let a = vregs[ins.uses[0]]
        let b = vregs[ins.uses[1]]
        vregs[ins.defVreg] = wMul(a, 0x9E37'i32) xor wAdd(b, 17'i32)
      of opJump:
        let tgt = ins.target0
        var tmp: array[MAX_EDGE_ARGS, int32]
        for k in 0..<int(ins.numBranchArgs0):
          tmp[k] = vregs[ins.branchArgs0[k]]
        for k in 0..<int(ins.numBranchArgs0):
          vregs[fn.blocks[tgt].params[k]] = tmp[k]
        bb = tgt
        break
      of opBranch:
        let cond = vregs[ins.uses[0]]
        if cond != 0:
          let tgt = ins.target0
          var tmp: array[MAX_EDGE_ARGS, int32]
          for k in 0..<int(ins.numBranchArgs0):
            tmp[k] = vregs[ins.branchArgs0[k]]
          for k in 0..<int(ins.numBranchArgs0):
            vregs[fn.blocks[tgt].params[k]] = tmp[k]
          bb = tgt
        else:
          let tgt = ins.target1
          var tmp: array[MAX_EDGE_ARGS, int32]
          for k in 0..<int(ins.numBranchArgs1):
            tmp[k] = vregs[ins.branchArgs1[k]]
          for k in 0..<int(ins.numBranchArgs1):
            vregs[fn.blocks[tgt].params[k]] = tmp[k]
          bb = tgt
        break
      of opRet:
        return (vregs[ins.uses[0]], true)
  return (0, false)

proc readLoc(pregs: array[MAX_PREGS, int32], spills: array[MAX_SPILL_SLOTS, int32], loc: PhysLoc): int32 =
  if loc.kind == locPReg: return pregs[loc.index]
  if loc.kind == locSpill: return spills[loc.index]
  return 0

proc writeLoc(pregs: var array[MAX_PREGS, int32], spills: var array[MAX_SPILL_SLOTS, int32], loc: PhysLoc, v: int32) =
  if loc.kind == locPReg: pregs[loc.index] = v
  elif loc.kind == locSpill: spills[loc.index] = v

proc applyEdgeMoves(pregs: var array[MAX_PREGS, int32], spills: var array[MAX_SPILL_SLOTS, int32],
                    sched: MoveSchedule, pred, succ: int16) =
  for e in 0..<int(sched.numEdges):
    if sched.edges[e].pred == pred and sched.edges[e].succ == succ:
      for m in 0..<int(sched.edges[e].count):
        let op = sched.edges[e].moves[m]
        if op.kind == 0:
          let v = readLoc(pregs, spills, op.src)
          writeLoc(pregs, spills, op.dst, v)
        else:
          let va = readLoc(pregs, spills, op.dst)
          let vb = readLoc(pregs, spills, op.src)
          writeLoc(pregs, spills, op.dst, vb)
          writeLoc(pregs, spills, op.src, va)
      return

proc applySplitMovesAt(pregs: var array[MAX_PREGS, int32], spills: var array[MAX_SPILL_SLOTS, int32],
                       sched: MoveSchedule, pt: int32) =
  for i in 0..<int(sched.numSplitPts):
    if sched.splitPts[i] == pt:
      for m in 0..<int(sched.splitLists[i].count):
        let op = sched.splitLists[i].moves[m]
        if op.kind == 0:
          let v = readLoc(pregs, spills, op.src)
          writeLoc(pregs, spills, op.dst, v)
        else:
          let va = readLoc(pregs, spills, op.dst)
          let vb = readLoc(pregs, spills, op.src)
          writeLoc(pregs, spills, op.dst, vb)
          writeLoc(pregs, spills, op.src, va)

proc execAllocated*(fn: SsaFunc, lv: LivenessInfo, bs: BundleStore,
                    res: IonAllocResult, sched: MoveSchedule,
                    args: openArray[int32]): (int32, bool) =
  var pregs: array[MAX_PREGS, int32]
  var spills: array[MAX_SPILL_SLOTS, int32]
  var bb = 0'i16
  var steps = 0

  while steps < 2048:
    steps += 1
    let blk = fn.blocks[bb]
    for iIdx in int(blk.instStart)..<int(blk.instEnd):
      let ins = fn.insts[iIdx]
      let earlyPt = int32(iIdx) * 3
      let latePt = earlyPt + 2

      applySplitMovesAt(pregs, spills, sched, earlyPt)
      applySplitMovesAt(pregs, spills, sched, earlyPt + 1)

      var u0 = 0'i32
      var u1 = 0'i32
      if ins.numUses >= 1:
        u0 = readLoc(pregs, spills, lookupVregLoc(lv, bs, ins.uses[0], earlyPt))
      if ins.numUses >= 2:
        u1 = readLoc(pregs, spills, lookupVregLoc(lv, bs, ins.uses[1], earlyPt))

      let dLoc = if ins.hasDef: lookupVregLoc(lv, bs, ins.defVreg, latePt)
                 else: PhysLoc(kind: locUnassigned, index: -1)

      case ins.op
      of opConst:
        writeLoc(pregs, spills, dLoc, ins.imm)
      of opArg:
        writeLoc(pregs, spills, dLoc, args[ins.imm])
      of opAdd:
        writeLoc(pregs, spills, dLoc, wAdd(u0, u1))
      of opSub:
        writeLoc(pregs, spills, dLoc, wSub(u0, u1))
      of opMul:
        writeLoc(pregs, spills, dLoc, wMul(u0, u1))
      of opXor:
        writeLoc(pregs, spills, dLoc, u0 xor u1)
      of opShl:
        writeLoc(pregs, spills, dLoc, cast[int32](cast[uint32](u0) shl (u1 and 31)))
      of opCmpLt:
        writeLoc(pregs, spills, dLoc, if u0 < u1: 1'i32 else: 0'i32)
      of opCallClobber:
        # Poison caller-saved physical registers {0..1} to prove nothing live across call was placed there!
        for r in 0..<MAX_CALLER_SAVED:
          pregs[r] = 0x7E57DEAD'i32
        writeLoc(pregs, spills, dLoc, wMul(u0, 0x9E37'i32) xor wAdd(u1, 17'i32))
      of opJump:
        let tgt = ins.target0
        applyEdgeMoves(pregs, spills, sched, bb, tgt)
        bb = tgt
        break
      of opBranch:
        let tgt = if u0 != 0: ins.target0 else: ins.target1
        applyEdgeMoves(pregs, spills, sched, bb, tgt)
        bb = tgt
        break
      of opRet:
        return (u0, true)

      applySplitMovesAt(pregs, spills, sched, latePt)
  return (0, false)
