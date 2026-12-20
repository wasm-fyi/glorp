import sym_ast
import solver

const MAX_FRAMES* = 64

type
  SymFrame* = object
    pc*: int32
    depth*: int32
    regs*: array[MAX_REGS, int32]
    conds*: array[MAX_PATH_CONDS, int32]
    nConds*: int32

  ExploreStats* = object
    pathsExplored*: uint32
    branchesPruned*: uint32
    panicsFound*: uint32
    verifiedCounterexamples*: uint32
    modelChecksum*: uint64

proc pushFrame(q: var array[MAX_FRAMES, SymFrame], qLen: var int32, src: SymFrame) =
  if qLen < MAX_FRAMES:
    copyMem(addr q[qLen], unsafeAddr src, sizeof(SymFrame))
    qLen += 1

proc exploreProgram*(prog: TargetProg, pool: var SymPool, maxDepth: int32): ExploreStats =
  resetPool(pool)
  var worklist: array[MAX_FRAMES, SymFrame]
  var qLen: int32 = 0

  var initFrame: SymFrame
  initFrame.pc = 0
  initFrame.depth = 0
  initFrame.nConds = 0
  for r in 0 ..< MAX_REGS:
    initFrame.regs[r] = pool.mkConst(0)
  pushFrame(worklist, qLen, initFrame)

  var stats = ExploreStats()
  while qLen > 0:
    qLen -= 1
    var cur: SymFrame
    copyMem(addr cur, addr worklist[qLen], sizeof(SymFrame))

    while cur.pc >= 0 and cur.pc < prog.len and cur.depth < maxDepth:
      cur.depth += 1
      let ins = prog.insts[cur.pc]
      case ins.op
      of opConst:
        cur.regs[ins.dst] = pool.mkConst(ins.imm)
        cur.pc += 1
      of opSymInput:
        cur.regs[ins.dst] = pool.mkVar(ins.a)
        cur.pc += 1
      of opCopy:
        cur.regs[ins.dst] = cur.regs[ins.a]
        cur.pc += 1
      of opAdd:
        cur.regs[ins.dst] = pool.mkBin(skAdd, cur.regs[ins.a], cur.regs[ins.b])
        cur.pc += 1
      of opSub:
        cur.regs[ins.dst] = pool.mkBin(skSub, cur.regs[ins.a], cur.regs[ins.b])
        cur.pc += 1
      of opMul:
        cur.regs[ins.dst] = pool.mkBin(skMul, cur.regs[ins.a], cur.regs[ins.b])
        cur.pc += 1
      of opAnd:
        cur.regs[ins.dst] = pool.mkBin(skAnd, cur.regs[ins.a], cur.regs[ins.b])
        cur.pc += 1
      of opShl:
        cur.regs[ins.dst] = pool.mkBin(skShl, cur.regs[ins.a], cur.regs[ins.b])
        cur.pc += 1
      of opCmpEq:
        cur.regs[ins.dst] = pool.mkBin(skEq, cur.regs[ins.a], cur.regs[ins.b])
        cur.pc += 1
      of opCmpNe:
        cur.regs[ins.dst] = pool.mkBin(skNe, cur.regs[ins.a], cur.regs[ins.b])
        cur.pc += 1
      of opCmpLt:
        cur.regs[ins.dst] = pool.mkBin(skLt, cur.regs[ins.a], cur.regs[ins.b])
        cur.pc += 1
      of opCmpLe:
        cur.regs[ins.dst] = pool.mkBin(skLe, cur.regs[ins.a], cur.regs[ins.b])
        cur.pc += 1
      of opJump:
        cur.pc = ins.imm
      of opBrIf:
        let condExpr = cur.regs[ins.a]
        let negExpr = pool.mkNegate(condExpr)

        # Test true branch feasibility
        var tConds = cur.conds
        var tN = cur.nConds
        if tN < MAX_PATH_CONDS:
          tConds[tN] = condExpr
          tN += 1
        let tRes = solvePath(pool, tConds, tN, prog.numInputs)

        # Test false branch feasibility
        var fConds = cur.conds
        var fN = cur.nConds
        if fN < MAX_PATH_CONDS:
          fConds[fN] = negExpr
          fN += 1
        let fRes = solvePath(pool, fConds, fN, prog.numInputs)

        if fRes.sat:
          var fFrame: SymFrame
          copyMem(addr fFrame, addr cur, sizeof(SymFrame))
          fFrame.conds = fConds
          fFrame.nConds = fN
          fFrame.pc = cur.pc + 1
          pushFrame(worklist, qLen, fFrame)
        else:
          stats.branchesPruned += 1

        if tRes.sat:
          cur.conds = tConds
          cur.nConds = tN
          cur.pc = ins.imm
        else:
          stats.branchesPruned += 1
          stats.pathsExplored += 1
          break
      of opAssert:
        let negAssert = pool.mkNegate(cur.regs[ins.a])
        var failConds = cur.conds
        var failN = cur.nConds
        if failN < MAX_PATH_CONDS:
          failConds[failN] = negAssert
          failN += 1
        let res = solvePath(pool, failConds, failN, prog.numInputs)
        if res.sat:
          stats.panicsFound += 1
          let conc = runConcrete(prog, res.model)
          if conc.panicked:
            stats.verifiedCounterexamples += 1
            for i in 0 ..< prog.numInputs:
              stats.modelChecksum = (stats.modelChecksum xor uint64(uint32(res.model[i]))) * 1099511628211'u64
        else:
          stats.branchesPruned += 1
        # Continue along asserted-true path
        if cur.nConds < MAX_PATH_CONDS:
          cur.conds[cur.nConds] = cur.regs[ins.a]
          cur.nConds += 1
        cur.pc += 1
      of opPanic:
        let res = solvePath(pool, cur.conds, cur.nConds, prog.numInputs)
        if res.sat:
          stats.panicsFound += 1
          let conc = runConcrete(prog, res.model)
          if conc.panicked:
            stats.verifiedCounterexamples += 1
            for i in 0 ..< prog.numInputs:
              stats.modelChecksum = (stats.modelChecksum xor uint64(uint32(res.model[i]))) * 1099511628211'u64
        stats.pathsExplored += 1
        break
      of opHalt:
        stats.pathsExplored += 1
        break
  stats
