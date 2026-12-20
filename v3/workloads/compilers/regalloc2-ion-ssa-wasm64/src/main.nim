import ssa_ir, liveness, bundles, ion_alloc, move_resolver, verifier

var
  gFn: SsaFunc
  gLv: LivenessInfo
  gBs: BundleStore
  gRes: IonAllocResult
  gSched: MoveSchedule

proc mix64(h: uint64, x: uint64): uint64 =
  var v = h xor x
  v *= 0x100000001b3'u64
  v = v xor (v shr 33)
  v *= 0xff51afd7ed558ccd'u64
  v = v xor (v shr 33)
  return v

# Case 1: High register pressure (4 PRegs, 12 live temps across call clobber!) + diamond merge
proc buildHighPressureCallCase(fn: var SsaFunc) =
  clearFunc(fn, 4, 3)
  let b0 = fn.addBlock(0)
  let b1 = fn.addBlock(0)
  let b2 = fn.addBlock(0)
  let b3 = fn.addBlock(0)
  let resP = fn.addBlockParam(b3)

  let a0 = fn.emitArg(b0, 0)
  let a1 = fn.emitArg(b0, 1)
  let a2 = fn.emitArg(b0, 2)
  # Create 8 live values spanning across a clobbering call!
  var temps: array[8, int16]
  temps[0] = fn.emitBin(b0, opAdd, a0, a1, true)
  temps[1] = fn.emitBin(b0, opXor, a1, a2)
  temps[2] = fn.emitBin(b0, opMul, a0, a2)
  temps[3] = fn.emitBin(b0, opSub, temps[0], temps[1])
  temps[4] = fn.emitBin(b0, opAdd, temps[2], temps[3])
  temps[5] = fn.emitBin(b0, opXor, temps[4], a0)
  temps[6] = fn.emitBin(b0, opAdd, temps[5], temps[1])
  temps[7] = fn.emitBin(b0, opSub, temps[6], temps[2])

  let c0 = fn.emitConst(b0, 0)
  let cond = fn.emitBin(b0, opCmpLt, a0, c0)
  fn.emitBranch(b0, cond, b1, [], b2, [])

  # b1 calls clobbering routine while all 8 temps are live -> forces eviction/splitting/spilling!
  let callOut = fn.emitCallClobber(b1, temps[0], temps[1])
  var acc1 = callOut
  for k in 2..<8:
    acc1 = fn.emitBin(b1, opAdd, acc1, temps[k], true)
  fn.emitJump(b1, b3, [acc1])

  # b2 computes alternative combination
  var acc2 = temps[7]
  for k in 0..<7:
    acc2 = fn.emitBin(b2, opXor, acc2, temps[k])
  fn.emitJump(b2, b3, [acc2])

  fn.emitRet(b3, resP)

# Case 2: Loop with multi-value parallel-move swap across backedge (a, b) <- (b, a + b)
proc buildLoopParallelSwapCase(fn: var SsaFunc, numPRegs: int8) =
  clearFunc(fn, numPRegs, 2)
  let bEntry = fn.addBlock(0)
  let bHdr = fn.addBlock(1)
  let bBody = fn.addBlock(1)
  let bExit = fn.addBlock(0)

  let iP = fn.addBlockParam(bHdr)
  let xP = fn.addBlockParam(bHdr)
  let yP = fn.addBlockParam(bHdr)
  let zP = fn.addBlockParam(bHdr)
  let outP = fn.addBlockParam(bExit)

  let n = fn.emitArg(bEntry, 0)
  let seed = fn.emitArg(bEntry, 1)
  let c0 = fn.emitConst(bEntry, 0)
  let c1 = fn.emitConst(bEntry, 1)
  let s2 = fn.emitBin(bEntry, opAdd, seed, c1)
  fn.emitJump(bEntry, bHdr, [c0, seed, s2, n])

  let loopCond = fn.emitBin(bHdr, opCmpLt, iP, zP)
  fn.emitBranch(bHdr, loopCond, bBody, [], bExit, [xP])

  # Inside loop body: call clobber + Fibonacci-like cyclic permutation (xP <- yP, yP <- xP ^ callRes, zP <- zP)
  let cRes = fn.emitCallClobber(bBody, xP, yP)
  let nx = yP
  let ny = fn.emitBin(bBody, opXor, xP, cRes)
  let one = fn.emitConst(bBody, 1)
  let ni = fn.emitBin(bBody, opAdd, iP, one, true)
  fn.emitJump(bBody, bHdr, [ni, nx, ny, zP])

  fn.emitRet(bExit, outP)

# Case 3: Procedural high-pressure SSA DAG + loop generator
proc nextRng(seed: var uint64): uint64 =
  seed += 0x9e3779b97f4a7c15'u64
  var z = seed
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  return z xor (z shr 31)

proc buildProceduralSsa(fn: var SsaFunc, caseIdx: int) =
  let pregs = int8(4 + (caseIdx mod 4))
  clearFunc(fn, pregs, 3)
  var rng = 0x55AA112233445566'u64 + uint64(caseIdx) * 0x9e3779b97f4a7c15'u64

  let b0 = fn.addBlock(0)
  let bHdr = fn.addBlock(1)
  let bThen = fn.addBlock(1)
  let bElse = fn.addBlock(1)
  let bJoin = fn.addBlock(1)
  let bExit = fn.addBlock(0)

  let cntP = fn.addBlockParam(bHdr)
  let accP = fn.addBlockParam(bHdr)
  let stateP = fn.addBlockParam(bHdr)
  let joinP = fn.addBlockParam(bJoin)
  let exitP = fn.addBlockParam(bExit)

  let a0 = fn.emitArg(b0, 0)
  let a1 = fn.emitArg(b0, 1)
  let a2 = fn.emitArg(b0, 2)

  # Pool of live values crossing into loop
  var liveVars: array[8, int16]
  liveVars[0] = fn.emitBin(b0, opAdd, a0, a1)
  liveVars[1] = fn.emitBin(b0, opXor, a1, a2)
  for k in 2..<8:
    let op = case (nextRng(rng) mod 3)
      of 0: opAdd
      of 1: opSub
      else: opXor
    liveVars[k] = fn.emitBin(b0, op, liveVars[k - 1], liveVars[k - 2], (k and 1) == 0)

  let initCnt = fn.emitConst(b0, 0)
  fn.emitJump(b0, bHdr, [initCnt, liveVars[6], liveVars[7]])

  let lim = fn.emitConst(bHdr, 6)
  let cond = fn.emitBin(bHdr, opCmpLt, cntP, lim)
  fn.emitBranch(bHdr, cond, bThen, [], bExit, [accP])

  # bThen branches on (accP & 1) -> bElse? Actually make bThen compute and jump to bJoin, or branch!
  # Let's make bHdr branch to bThen/bExit, and bThen branch to bElse/bJoin? Wait: bElse has 0 preds if not linked!
  # Let's link bHdr -> (bThen, bExit), bThen -> (bElse, bJoin), bElse -> bJoin, bJoin -> bHdr!
  #Wait: bThen already jumped? No, replace bThen above cleanly:
  let one = fn.emitConst(bThen, 1)
  let odd = fn.emitBin(bThen, opXor, accP, stateP)
  let cmp = fn.emitBin(bThen, opCmpLt, odd, accP)
  let tVal = fn.emitCallClobber(bThen, accP, liveVars[int(nextRng(rng) mod 8)])
  fn.emitBranch(bThen, cmp, bElse, [], bJoin, [tVal])

  let eVal = fn.emitBin(bElse, opMul, stateP, liveVars[int(nextRng(rng) mod 8)])
  let eVal2 = fn.emitBin(bElse, opAdd, eVal, liveVars[0])
  fn.emitJump(bElse, bJoin, [eVal2])

  let nextAcc = fn.emitBin(bJoin, opXor, joinP, liveVars[int(nextRng(rng) mod 8)], true)
  let nextState = fn.emitBin(bJoin, opAdd, stateP, one)
  let nextCnt = fn.emitBin(bJoin, opAdd, cntP, one, true)
  fn.emitJump(bJoin, bHdr, [nextCnt, nextAcc, nextState])

  fn.emitRet(bExit, exitP)

proc runAndVerify(fn: var SsaFunc, args: openArray[int32], digest: var uint64): uint64 =
  computeLiveness(fn, gLv)
  buildAndCoalesceBundles(fn, gLv, gBs)
  runIonAllocator(fn, gLv, gBs, gRes)
  buildEdgeMoves(fn, gLv, gBs, gRes, gSched)

  let (vOut, vOk) = execVirtualSsa(fn, args)
  if not vOk:
    return 0xDEAD0001'u64
  let (aOut, aOk) = execAllocated(fn, gLv, gBs, gRes, gSched, args)
  if not aOk:
    return 0xDEAD0002'u64
  if vOut != aOut:
    return 0xDEAD0003'u64

  digest = mix64(digest, uint64(uint32(aOut)))
  digest = mix64(digest, uint64(gRes.evictions))
  digest = mix64(digest, uint64(gRes.splits))
  digest = mix64(digest, uint64(gRes.spills))
  digest = mix64(digest, uint64(gRes.numSpillSlots))
  return 0'u64

proc benchmark*(): uint64 {.exportc.} =
  var digest = 0xcbf29ce484222325'u64

  # Case 1: High register pressure across call clobber
  buildHighPressureCallCase(gFn)
  for t in -2..3:
    let args = [int32(t), int32(t * 7 + 13), int32(t * 11 - 5)]
    let err = runAndVerify(gFn, args, digest)
    if err != 0: return err

  # Case 2: Cyclic parallel-move swap across loop backedge under 4, 5, 6 PRegs
  for p in 4'i8..6'i8:
    buildLoopParallelSwapCase(gFn, p)
    let args = [8'i32, 0x1234'i32 + int32(p)]
    let err = runAndVerify(gFn, args, digest)
    if err != 0: return err or (uint64(p) shl 8)

  # Case 3: 16 procedural multi-block high-pressure SSA functions
  for c in 0..<16:
    buildProceduralSsa(gFn, c)
    let args = [int32(10 + c * 3), int32(25 - c * 2), int32(7 + c * 5)]
    let err = runAndVerify(gFn, args, digest)
    if err != 0: return err or (uint64(c) shl 16)

  return digest
