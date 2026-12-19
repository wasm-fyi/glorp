import mercury_ir

proc mercVmRun(stPtr: int32): int32 {.importc: "merc_vm_run", cdecl.}

var
  gState {.align(16).}: MercVmState
  gCode {.align(16).}: array[256, MercInsn]
  gRegs {.align(16).}: array[16, int32]
  gCallStack {.align(16).}: array[64, int32]
  gCpStack {.align(16).}: array[16 * 20, int32]
  gTermHeap {.align(16).}: array[1024, int32]

proc buildProgram*(progId: int32, seed: int32, p: var MercProg) =
  p.len = 0
  p.predCount = 0

  if progId == 0:
    # Program 0: det tail-recursive list builder + sum-fold with LCO tail-call!
    p.preds[0] = PredSig(id: 0, det: detDet, inInstMask: 0b0011'u32, outInstMask: 0b0111'u32, usesLco: true)
    p.preds[1] = PredSig(id: 1, det: detDet, inInstMask: 0b0101'u32, outInstMask: 0b1101'u32, usesLco: true)
    p.predCount = 2

    # r0=N(60), r1=list_acc(0=nil), r2=tmp, r3=sum_acc, r4=const1, r5=const0, r6=head, r7=tail
    p.emit(OpLoadConst, 0, 60, 0)
    p.emit(OpLoadConst, 1, 0, 0)
    p.emit(OpLoadConst, 3, seed and 1023, 0)
    p.emit(OpLoadConst, 4, 1, 0)
    p.emit(OpLoadConst, 5, 0, 0)
    let callBuild = p.emit(OpCallDet, 0, 0, 0)
    let callFold = p.emit(OpCallDet, 0, 0, 0)
    p.emit(OpHalt, 3, 0, 0)

    # build_list(r0=n, r1=acc) [det, tail-recursive LCO]
    let buildPc = p.len
    p.insns[callBuild].a = buildPc
    let sw0 = p.emit(OpSwitchTag, 0, 0, 0)
    let buildBase = p.len
    p.emit(OpProceed, 0, 0, 0)
    let buildStep = p.len
    p.insns[sw0].b = buildBase
    p.insns[sw0].c = buildStep
    p.emit(OpArith, arithReg(2, ArithMul), 0, 0)
    p.emit(OpArith, arithReg(2, ArithAddImm), 2, (seed and 31) + 3)
    p.emit(OpConsMake, 1, 2, 1)
    p.emit(OpArith, arithReg(0, ArithSub), 0, 4)
    p.emit(OpTailCall, buildPc, 0, 0)

    # fold_list(r1=list, r3=acc) [det + semidet deconstruct + LCO]
    let foldPc = p.len
    p.insns[callFold].a = foldPc
    let sw1 = p.emit(OpSwitchTag, 1, 0, 0)
    let foldBase = p.len
    p.emit(OpProceed, 0, 0, 0)
    let foldStep = p.len
    p.insns[sw1].b = foldBase
    p.insns[sw1].c = foldStep
    p.emit(OpDeconstruct, 1, 6, 7)
    p.emit(OpArith, arithReg(3, ArithMul), 3, 4) # no-op *1 then xor/add
    p.emit(OpArith, arithReg(3, ArithAdd), 3, 6)
    p.emit(OpArith, arithReg(3, ArithXor), 3, 6)
    p.emit(OpMove, 1, 7, 0)
    p.emit(OpTailCall, foldPc, 0, 0)

  elif progId == 1:
    # Program 1: semidet predicate chain with branch-hinting fast paths
    p.preds[0] = PredSig(id: 0, det: detSemidet, inInstMask: 0b0011'u32, outInstMask: 0b0111'u32, usesLco: true)
    p.predCount = 1

    # r0=i, r1=limit(48), r2=acc, r3=1, r4=x, r5=y, r6=0, r7=const_2
    p.emit(OpLoadConst, 0, 0, 0)
    p.emit(OpLoadConst, 1, 48, 0)
    p.emit(OpLoadConst, 2, seed, 0)
    p.emit(OpLoadConst, 3, 1, 0)
    p.emit(OpLoadConst, 6, 0, 0)
    p.emit(OpLoadConst, 7, 2, 0)
    let lpPc = p.len
    let chk = p.emit(OpCheckLt, 0, 1, 0)
    # Call semidet check(r0 -> r4)
    p.emit(OpArith, arithReg(4, ArithAddImm), 0, 7)
    p.emit(OpArith, arithReg(5, ArithAddImm), 0, 7)
    # semidet unify (succeeds almost always!)
    let u0 = p.emit(OpUnifyEq, 4, 5, 0)
    p.emit(OpArith, arithReg(4, ArithMod), 0, 7)
    # Fails when i is odd -> goes to else branch!
    let u1 = p.emit(OpUnifyEq, 4, 6, 0)
    p.emit(OpArith, arithReg(2, ArithAdd), 2, 0)
    p.emit(OpArith, arithReg(2, ArithMul), 2, 7)
    let nextStep = p.emit(OpArith, arithReg(0, ArithAdd), 0, 3)
    p.emit(OpTailCall, lpPc, 0, 0)
    let oddBranch = p.len
    p.insns[u1].c = oddBranch
    p.emit(OpArith, arithReg(2, ArithXor), 2, 0)
    p.emit(OpArith, arithReg(0, ArithAdd), 0, 3)
    p.emit(OpTailCall, lpPc, 0, 0)
    let donePc = p.len
    p.insns[chk].c = donePc
    p.insns[u0].c = donePc
    p.emit(OpHalt, 2, 0, 0)

  elif progId == 2:
    # Program 2: nondet 3-variable graph coloring with choice points & backtracking
    # Find (r0, r1, r2) in {0, 1, 2} where r0 != r1, r1 != r2, r0 != r2, and (r0+r1+r2) matches target
    p.preds[0] = PredSig(id: 0, det: detNondet, inInstMask: 0b0000'u32, outInstMask: 0b0111'u32, usesLco: false)
    p.predCount = 1

    # r0,r1,r2 = colors; r4=target sum (3); r5=acc; r6=tmp; r7=seed
    p.emit(OpLoadConst, 4, 3, 0)
    p.emit(OpLoadConst, 7, seed and 15, 0)
    # Choice for r0 in {0, 1, 2}
    let tryR0_1 = p.emit(OpTryChoice, 0, 0, 0)
    p.emit(OpLoadConst, 0, 0, 0)
    let gotR0 = p.emit(OpTailCall, 0, 0, 0)
    let altR0_1 = p.len
    p.insns[tryR0_1].a = altR0_1
    p.emit(OpTrustChoice, 0, 0, 0)
    let tryR0_2 = p.emit(OpTryChoice, 0, 0, 0)
    p.emit(OpLoadConst, 0, 1, 0)
    let gotR0b = p.emit(OpTailCall, 0, 0, 0)
    let altR0_2 = p.len
    p.insns[tryR0_2].a = altR0_2
    p.emit(OpTrustChoice, 0, 0, 0)
    p.emit(OpLoadConst, 0, 2, 0)

    let afterR0 = p.len
    p.insns[gotR0].a = afterR0
    p.insns[gotR0b].a = afterR0

    # Choice for r1 in {0, 1, 2}
    let tryR1_1 = p.emit(OpTryChoice, 0, 0, 0)
    p.emit(OpLoadConst, 1, 0, 0)
    let gotR1 = p.emit(OpTailCall, 0, 0, 0)
    let altR1_1 = p.len
    p.insns[tryR1_1].a = altR1_1
    p.emit(OpTrustChoice, 0, 0, 0)
    let tryR1_2 = p.emit(OpTryChoice, 0, 0, 0)
    p.emit(OpLoadConst, 1, 1, 0)
    let gotR1b = p.emit(OpTailCall, 0, 0, 0)
    let altR1_2 = p.len
    p.insns[tryR1_2].a = altR1_2
    p.emit(OpTrustChoice, 0, 0, 0)
    p.emit(OpLoadConst, 1, 2, 0)

    let afterR1 = p.len
    p.insns[gotR1].a = afterR1
    p.insns[gotR1b].a = afterR1

    # Require r0 != r1: if r0 == r1 -> Fail!
    let neq01 = p.emit(OpUnifyEq, 0, 1, 0)
    p.emit(OpFail, 0, 0, 0)
    p.insns[neq01].c = p.len

    # Choice for r2 in {0, 1, 2}
    let tryR2_1 = p.emit(OpTryChoice, 0, 0, 0)
    p.emit(OpLoadConst, 2, 0, 0)
    let gotR2 = p.emit(OpTailCall, 0, 0, 0)
    let altR2_1 = p.len
    p.insns[tryR2_1].a = altR2_1
    p.emit(OpTrustChoice, 0, 0, 0)
    let tryR2_2 = p.emit(OpTryChoice, 0, 0, 0)
    p.emit(OpLoadConst, 2, 1, 0)
    let gotR2b = p.emit(OpTailCall, 0, 0, 0)
    let altR2_2 = p.len
    p.insns[tryR2_2].a = altR2_2
    p.emit(OpTrustChoice, 0, 0, 0)
    p.emit(OpLoadConst, 2, 2, 0)

    let afterR2 = p.len
    p.insns[gotR2].a = afterR2
    p.insns[gotR2b].a = afterR2

    # Require r0 == (2 if seed odd else 1) to force backtracking!
    p.emit(OpLoadConst, 8, (seed and 1) + 1, 0)
    p.emit(OpUnifyEq, 0, 8, -1)

    let neq02 = p.emit(OpUnifyEq, 0, 2, 0)
    p.emit(OpFail, 0, 0, 0)
    p.insns[neq02].c = p.len

    let neq12 = p.emit(OpUnifyEq, 1, 2, 0)
    p.emit(OpFail, 0, 0, 0)
    p.insns[neq12].c = p.len

    p.emit(OpArith, arithReg(5, ArithAdd), 0, 1)
    p.emit(OpArith, arithReg(5, ArithAdd), 5, 2)
    p.emit(OpUnifyEq, 5, 4, -1)
    p.emit(OpArith, arithReg(5, ArithAdd), 5, 7)
    p.emit(OpArith, arithReg(5, ArithXor), 5, 1)
    p.emit(OpHalt, 5, 0, 0)

  else:
    # Program 3: Unique-mode (di->uo) state-threaded Fibonacci/collatz accumulator with LCO
    p.preds[0] = PredSig(id: 0, det: detDet, inInstMask: 0b0111'u32, outInstMask: 0b1111'u32, usesLco: true)
    p.predCount = 1

    # r0=n(36), r1=a(1), r2=b(seed&31 + 1), r3=1, r4=tmp
    p.emit(OpLoadConst, 0, 36, 0)
    p.emit(OpLoadConst, 1, 1, 0)
    p.emit(OpLoadConst, 2, (seed and 31) + 1, 0)
    p.emit(OpLoadConst, 3, 1, 0)
    let fibLp = p.len
    let sw = p.emit(OpSwitchTag, 0, 0, 0)
    let basePc = p.len
    p.emit(OpHalt, 2, 0, 0)
    let stepPc = p.len
    p.insns[sw].b = basePc
    p.insns[sw].c = stepPc
    p.emit(OpArith, arithReg(4, ArithAdd), 1, 2)
    p.emit(OpArith, arithReg(4, ArithXor), 4, 0)
    p.emit(OpMove, 1, 2, 0)
    p.emit(OpMove, 2, 4, 0)
    p.emit(OpArith, arithReg(0, ArithSub), 0, 3)
    p.emit(OpTailCall, fibLp, 0, 0)

proc runProgram*(progId: int32, seed: int32): uint64 =
  var p: MercProg
  buildProgram(progId, seed, p)
  let modeHash = checkModes(p)

  var i: int32 = 0
  while i < p.len:
    gCode[i] = p.insns[i]
    i += 1
  i = 0
  while i < 16:
    gRegs[i] = 0
    i += 1

  gState.pc = 0
  gState.codePtr = cast[int32](addr gCode[0])
  gState.codeLen = p.len
  gState.regsPtr = cast[int32](addr gRegs[0])
  gState.callStackPtr = cast[int32](addr gCallStack[0])
  gState.csp = 0
  gState.cpStackPtr = cast[int32](addr gCpStack[0])
  gState.cpTop = 0
  gState.heapPtr = cast[int32](addr gTermHeap[0])
  gState.heapTop = 1
  gState.steps = 0
  gState.tailCalls = 0
  gState.semidetOk = 0
  gState.backtracks = 0
  gState.traceHash = 0x811c9dc5'u32
  gState.resultVal = 0

  let rv = mercVmRun(cast[int32](addr gState))
  let hi = modeHash xor gState.traceHash xor uint32(gState.tailCalls shl 16)
  let lo = uint32(rv) xor uint32(gState.steps) xor uint32(gState.semidetOk shl 8) xor uint32(gState.backtracks shl 20)
  result = (uint64(hi) shl 32) or uint64(lo)
