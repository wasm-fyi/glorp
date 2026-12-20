{.push checks: off.}

import types
import wam

const
  ATOM_NIL* = 0'i32
  ATOM_A*   = 1'i32
  ATOM_B*   = 2'i32
  ATOM_BAD1*  = 10'i32
  ATOM_BAD2*  = 11'i32
  ATOM_GOOD1* = 12'i32
  ATOM_GOOD2* = 13'i32
  ATOM_GOOD3* = 14'i32
  ATOM_ALT1*  = 15'i32
  ATOM_ALT2*  = 16'i32
  ATOM_ALT3*  = 17'i32
  ATOM_RED*   = 20'i32
  ATOM_GREEN* = 21'i32
  ATOM_BLUE*  = 22'i32

  FNC_NODE2* = packFnc(1, 2)
  FNC_F2*    = packFnc(2, 2)
  FNC_G2*    = packFnc(3, 2)
  FNC_H2*    = packFnc(4, 2)
  FNC_PAIR2* = packFnc(5, 2)

  MAX_LABELS = 128
  MAX_FIXUPS = 256

type
  FixupKind = enum
    fkA
    fkSwitch

  Fixup = object
    pc: int32
    kind: FixupKind
    l0, l1, l2, l3, l4: int32

  WamBuilder* = object
    labels: array[MAX_LABELS, int32]
    numLabels: int32
    fixups: array[MAX_FIXUPS, Fixup]
    numFixups: int32

proc initBuilder*(b: var WamBuilder, vm: var WamVM) =
  vm.resetWam()
  b.numLabels = 0
  b.numFixups = 0
  for i in 0 ..< MAX_LABELS: b.labels[i] = -1

proc newLabel*(b: var WamBuilder): int32 =
  let id = b.numLabels
  b.labels[id] = -1
  b.numLabels += 1
  id

proc bindLabel*(b: var WamBuilder, vm: var WamVM, lbl: int32) =
  b.labels[lbl] = vm.codeLen

proc emit*(vm: var WamVM, op: WamOpcode, a: int32 = 0, b: int32 = 0, c: int32 = 0, d: int32 = 0, e: int32 = 0) =
  if vm.codeLen < MAX_CODE:
    vm.code[vm.codeLen] = WamInstr(op: op, a: a, b: b, c: c, d: d, e: e)
    vm.codeLen += 1

proc emitJumpLabel*(b: var WamBuilder, vm: var WamVM, op: WamOpcode, lbl: int32, argB: int32 = 0) =
  let pc = vm.codeLen
  vm.emit(op, 0, argB)
  b.fixups[b.numFixups] = Fixup(pc: pc, kind: fkA, l0: lbl)
  b.numFixups += 1

proc link*(b: var WamBuilder, vm: var WamVM): bool =
  for i in 0 ..< b.numFixups:
    let fx = b.fixups[i]
    case fx.kind
    of fkA:
      let target = b.labels[fx.l0]
      if target < 0: return false
      vm.code[fx.pc].a = target
    of fkSwitch:
      if fx.l0 >= 0: vm.code[fx.pc].a = b.labels[fx.l0]
      if fx.l1 >= 0: vm.code[fx.pc].b = b.labels[fx.l1]
      if fx.l2 >= 0: vm.code[fx.pc].c = b.labels[fx.l2]
      if fx.l3 >= 0: vm.code[fx.pc].d = b.labels[fx.l3]
      if fx.l4 >= 0: vm.code[fx.pc].e = b.labels[fx.l4]
  true

proc emitIntList*(vm: var WamVM, vals: ptr UncheckedArray[int32], count: int32, targetX: int32, tmpX: int32) =
  vm.emit(opPutCon, ATOM_NIL, targetX)
  var i = count - 1
  while i >= 0:
    vm.emit(opPutLis, tmpX)
    vm.emit(opUnifyInt, vals[i])
    vm.emit(opUnifyValX, targetX)
    vm.emit(opPutValX, tmpX, targetX)
    i -= 1

# Append/3 + Nrev/2 definitions
proc emitAppendAndNrev*(b: var WamBuilder, vm: var WamVM, lAppend: int32, lNrev: int32) =
  let lAppC2 = b.newLabel()
  let lNrevC2 = b.newLabel()

  # append([], L, L).
  # append([H|T], L, [H|R]) :- append(T, L, R).
  b.bindLabel(vm, lAppend)
  b.emitJumpLabel(vm, opTryMeElse, lAppC2)
  vm.emit(opGetCon, ATOM_NIL, 0)
  vm.emit(opGetValX, 1, 2)
  vm.emit(opProceed)

  b.bindLabel(vm, lAppC2)
  vm.emit(opTrustMe)
  vm.emit(opGetLis, 0)
  vm.emit(opUnifyVarX, 3)         # X3 = H
  vm.emit(opUnifyVarX, 0)         # X0 = T
  vm.emit(opGetLis, 2)
  vm.emit(opUnifyValX, 3)         # H
  vm.emit(opUnifyVarX, 2)         # X2 = R
  b.emitJumpLabel(vm, opExecute, lAppend, 3)

  # nrev([], []).
  # nrev([H|T], R) :- nrev(T, RT), append(RT, [H], R).
  b.bindLabel(vm, lNrev)
  b.emitJumpLabel(vm, opTryMeElse, lNrevC2)
  vm.emit(opGetCon, ATOM_NIL, 0)
  vm.emit(opGetCon, ATOM_NIL, 1)
  vm.emit(opProceed)

  b.bindLabel(vm, lNrevC2)
  vm.emit(opTrustMe)
  vm.emit(opAllocate, 4)          # Y0=H, Y1=R, Y2=RT, Y3=singleton [H]
  vm.emit(opGetLis, 0)
  vm.emit(opUnifyVarY, 0)         # Y0 = H
  vm.emit(opUnifyVarX, 0)         # X0 = T
  vm.emit(opGetVarY, 1, 1)        # Y1 = R
  vm.emit(opPutVarY, 2, 1)        # X1 = RT (Y2)
  b.emitJumpLabel(vm, opCall, lNrev, 2)
  # Build [H] in Y3/X1
  vm.emit(opPutCon, ATOM_NIL, 4)
  vm.emit(opPutLis, 1)
  vm.emit(opUnifyLocalValY, 0)
  vm.emit(opUnifyValX, 4)
  vm.emit(opPutValY, 2, 0)        # X0 = RT
  vm.emit(opPutValY, 1, 2)        # X2 = R
  vm.emit(opDeallocate)
  b.emitJumpLabel(vm, opExecute, lAppend, 3)

# Program 1: Nrev + All-Splits via backtracking
proc runAppendAndNrevProgram*(): bool =
  var b: WamBuilder
  b.initBuilder(gWam)

  let m1 = b.newLabel()
  let m2 = b.newLabel()
  let appL = b.newLabel()
  let nrevL = b.newLabel()

  b.emitJumpLabel(gWam, opExecute, m1, 0)
  b.emitAppendAndNrev(gWam, appL, nrevL)

  # Query 1: nrev([1..10], R), record(R)
  b.bindLabel(gWam, m1)
  gWam.emit(opAllocate, 1)
  var q1List = [1'i32, 2, 3, 4, 5, 6, 7, 8, 9, 10]
  emitIntList(gWam, cast[ptr UncheckedArray[int32]](addr q1List[0]), 10'i32, 0, 3)
  gWam.emit(opPutVarY, 0, 1)
  b.emitJumpLabel(gWam, opCall, nrevL, 2)
  gWam.emit(opPutValY, 0, 0)
  gWam.emit(opRecordSolution, 0)
  gWam.emit(opDeallocate)
  gWam.emit(opHalt)

  # Query 2: append(X, Y, [10,20,30,40,50,60]), record(X), record(Y), fail
  b.bindLabel(gWam, m2)
  gWam.emit(opAllocate, 2)
  gWam.emit(opPutVarY, 0, 0)
  gWam.emit(opPutVarY, 1, 1)
  var q2List = [10'i32, 20, 30, 40, 50, 60]
  emitIntList(gWam, cast[ptr UncheckedArray[int32]](addr q2List[0]), 6'i32, 2, 3)
  b.emitJumpLabel(gWam, opCall, appL, 3)
  gWam.emit(opPutValY, 0, 0)
  gWam.emit(opRecordSolution, 0)
  gWam.emit(opPutValY, 1, 0)
  gWam.emit(opRecordSolution, 0)
  gWam.emit(opFail)

  if not b.link(gWam): return false

  # Run Query 1
  gWam.resetRuntimeOnly()
  if not gWam.runWam(0): return false
  if gWam.solCount != 1'u32: return false

  # Run Query 2 (save Query 1's hash)
  let h1 = gWam.solHash
  gWam.resetRuntimeOnly()
  gWam.solHash = h1
  let m2Pc = b.labels[m2]
  discard gWam.runWam(m2Pc)
  # 7 splits x 2 records (X and Y) = 14 records
  gWam.solCount == 14'u32

# Program 2: Deep Structure Unification + Trail Undo Verification
proc runDeepUnifyProgram*(): bool =
  var b: WamBuilder
  b.initBuilder(gWam)

  let lQuery = b.newLabel()
  let lMatch = b.newLabel()
  let lC2 = b.newLabel()
  let lC3 = b.newLabel()

  b.emitJumpLabel(gWam, opExecute, lQuery, 0)

  # match_tree(node(f(X, g(Y, C)), h(Y, Z))):
  # Clause 1: node(f(bad1, g(bad2, b)), h(bad2, good3)) -> fails on 'b' vs 'a' AFTER binding X and Y!
  b.bindLabel(gWam, lMatch)
  b.emitJumpLabel(gWam, opTryMeElse, lC2)
  gWam.emit(opGetStr, FNC_NODE2, 0)
  gWam.emit(opUnifyVarX, 1)         # X1 = f(...)
  gWam.emit(opUnifyVarX, 2)         # X2 = h(...)
  gWam.emit(opGetStr, FNC_F2, 1)
  gWam.emit(opUnifyCon, ATOM_BAD1)
  gWam.emit(opUnifyVarX, 3)         # X3 = g(...)
  gWam.emit(opGetStr, FNC_G2, 3)
  gWam.emit(opUnifyCon, ATOM_BAD2)
  gWam.emit(opUnifyCon, ATOM_B)     # FAILS because query has ATOM_A!
  gWam.emit(opProceed)

  # Clause 2: node(f(good1, g(good2, a)), h(good2, good3)) -> succeeds!
  b.bindLabel(gWam, lC2)
  b.emitJumpLabel(gWam, opRetryMeElse, lC3)
  gWam.emit(opGetStr, FNC_NODE2, 0)
  gWam.emit(opUnifyVarX, 1)
  gWam.emit(opUnifyVarX, 2)
  gWam.emit(opGetStr, FNC_F2, 1)
  gWam.emit(opUnifyCon, ATOM_GOOD1)
  gWam.emit(opUnifyVarX, 3)
  gWam.emit(opGetStr, FNC_G2, 3)
  gWam.emit(opUnifyCon, ATOM_GOOD2)
  gWam.emit(opUnifyCon, ATOM_A)
  gWam.emit(opGetStr, FNC_H2, 2)
  gWam.emit(opUnifyCon, ATOM_GOOD2)
  gWam.emit(opUnifyCon, ATOM_GOOD3)
  gWam.emit(opProceed)

  # Clause 3: node(f(alt1, g(alt2, a)), h(alt2, alt3)) -> succeeds!
  b.bindLabel(gWam, lC3)
  gWam.emit(opTrustMe)
  gWam.emit(opGetStr, FNC_NODE2, 0)
  gWam.emit(opUnifyVarX, 1)
  gWam.emit(opUnifyVarX, 2)
  gWam.emit(opGetStr, FNC_F2, 1)
  gWam.emit(opUnifyCon, ATOM_ALT1)
  gWam.emit(opUnifyVarX, 3)
  gWam.emit(opGetStr, FNC_G2, 3)
  gWam.emit(opUnifyCon, ATOM_ALT2)
  gWam.emit(opUnifyCon, ATOM_A)
  gWam.emit(opGetStr, FNC_H2, 2)
  gWam.emit(opUnifyCon, ATOM_ALT2)
  gWam.emit(opUnifyCon, ATOM_ALT3)
  gWam.emit(opProceed)

  # Query: build node(f(X, g(Y, a)), h(Y, Z)), call match_tree, record result, fail
  b.bindLabel(gWam, lQuery)
  gWam.emit(opAllocate, 4)          # Y0=X, Y1=Y, Y2=Z, Y3=Term
  # g(Y, a) -> X4
  gWam.emit(opPutStr, FNC_G2, 4)
  gWam.emit(opUnifyVarY, 1)         # Y1 = Y
  gWam.emit(opUnifyCon, ATOM_A)
  # f(X, X4) -> X5
  gWam.emit(opPutStr, FNC_F2, 5)
  gWam.emit(opUnifyVarY, 0)         # Y0 = X
  gWam.emit(opUnifyValX, 4)
  # h(Y, Z) -> X6
  gWam.emit(opPutStr, FNC_H2, 6)
  gWam.emit(opUnifyValY, 1)         # Y1 = Y
  gWam.emit(opUnifyVarY, 2)         # Y2 = Z
  # node(X5, X6) -> X0 / Y3
  gWam.emit(opPutStr, FNC_NODE2, 0)
  gWam.emit(opUnifyValX, 5)
  gWam.emit(opUnifyValX, 6)
  gWam.emit(opGetVarY, 3, 0)

  b.emitJumpLabel(gWam, opCall, lMatch, 1)
  gWam.emit(opPutValY, 3, 0)
  gWam.emit(opRecordSolution, 0)
  gWam.emit(opFail)

  if not b.link(gWam): return false
  gWam.resetRuntimeOnly()
  discard gWam.runWam(0)
  gWam.solCount == 2'u32 and gWam.trailCount > 0'u64 and gWam.backtrackCount >= 3'u64

# Program 3: N-Queens in WAM Prolog (returns exact solution count)
proc runNQueensProgram*(nQueens: int32, expectedSols: uint32): bool =
  var b: WamBuilder
  b.initBuilder(gWam)

  let lQuery = b.newLabel()
  let lQueens = b.newLabel()
  let lPerm = b.newLabel()
  let lPermC2 = b.newLabel()
  let lSelect = b.newLabel()
  let lSelC2 = b.newLabel()
  let lSafe = b.newLabel()
  let lSafeC2 = b.newLabel()
  let lNoAtk = b.newLabel()
  let lNoAtkC2 = b.newLabel()

  b.emitJumpLabel(gWam, opExecute, lQuery, 0)

  # select(X, [X|Xs], Xs).
  # select(X, [Y|Ys], [Y|Zs]) :- select(X, Ys, Zs).
  b.bindLabel(gWam, lSelect)
  b.emitJumpLabel(gWam, opTryMeElse, lSelC2)
  gWam.emit(opGetLis, 1)
  gWam.emit(opUnifyValX, 0)
  gWam.emit(opUnifyVarX, 3)
  gWam.emit(opGetValX, 3, 2)
  gWam.emit(opProceed)

  b.bindLabel(gWam, lSelC2)
  gWam.emit(opTrustMe)
  gWam.emit(opGetLis, 1)
  gWam.emit(opUnifyVarX, 3)         # X3 = Y
  gWam.emit(opUnifyVarX, 1)         # X1 = Ys
  gWam.emit(opGetLis, 2)
  gWam.emit(opUnifyValX, 3)         # Y
  gWam.emit(opUnifyVarX, 2)         # X2 = Zs
  b.emitJumpLabel(gWam, opExecute, lSelect, 3)

  # perm([], []).
  # perm(Qs, [Y|Ys]) :- select(Y, Qs, Rs), perm(Rs, Ys).
  b.bindLabel(gWam, lPerm)
  b.emitJumpLabel(gWam, opTryMeElse, lPermC2)
  gWam.emit(opGetCon, ATOM_NIL, 0)
  gWam.emit(opGetCon, ATOM_NIL, 1)
  gWam.emit(opProceed)

  b.bindLabel(gWam, lPermC2)
  gWam.emit(opTrustMe)
  gWam.emit(opAllocate, 2)          # Y0=Ys, Y1=Rs
  gWam.emit(opGetVarX, 3, 0)        # X3 = Qs
  gWam.emit(opGetLis, 1)
  gWam.emit(opUnifyVarX, 0)         # X0 = Y
  gWam.emit(opUnifyVarY, 0)         # Y0 = Ys
  gWam.emit(opPutValX, 3, 1)        # X1 = Qs
  gWam.emit(opPutVarY, 1, 2)        # X2 = Rs
  b.emitJumpLabel(gWam, opCall, lSelect, 3)
  gWam.emit(opPutValY, 1, 0)        # X0 = Rs
  gWam.emit(opPutValY, 0, 1)        # X1 = Ys
  gWam.emit(opDeallocate)
  b.emitJumpLabel(gWam, opExecute, lPerm, 2)

  # no_attack(_, [], _).
  # no_attack(Q, [Q1|Qs], D) :- abs_diff_neq(Q, Q1, D), D1 is D+1, no_attack(Q, Qs, D1).
  b.bindLabel(gWam, lNoAtk)
  b.emitJumpLabel(gWam, opTryMeElse, lNoAtkC2)
  gWam.emit(opGetCon, ATOM_NIL, 1)
  gWam.emit(opProceed)

  b.bindLabel(gWam, lNoAtkC2)
  gWam.emit(opTrustMe)
  gWam.emit(opGetLis, 1)
  gWam.emit(opUnifyVarX, 3)         # X3 = Q1
  gWam.emit(opUnifyVarX, 1)         # X1 = Qs
  gWam.emit(opBuiltinAbsDiffNeq, 0, 3, 2) # |Q - Q1| != D and Q != Q1
  gWam.emit(opPutInt, 1, 4)         # X4 = 1
  gWam.emit(opPutVarX, 5, 5)        # X5 = fresh D1
  gWam.emit(opBuiltinAdd, 2, 4, 5)  # D1 = D + 1
  gWam.emit(opPutValX, 5, 2)        # X2 = D1
  b.emitJumpLabel(gWam, opExecute, lNoAtk, 3)

  # safe([]).
  # safe([Q|Qs]) :- no_attack(Q, Qs, 1), safe(Qs).
  b.bindLabel(gWam, lSafe)
  b.emitJumpLabel(gWam, opTryMeElse, lSafeC2)
  gWam.emit(opGetCon, ATOM_NIL, 0)
  gWam.emit(opProceed)

  b.bindLabel(gWam, lSafeC2)
  gWam.emit(opTrustMe)
  gWam.emit(opAllocate, 1)          # Y0 = Qs
  gWam.emit(opGetLis, 0)
  gWam.emit(opUnifyVarX, 0)         # X0 = Q
  gWam.emit(opUnifyVarY, 0)         # Y0 = Qs
  gWam.emit(opPutValY, 0, 1)        # X1 = Qs
  gWam.emit(opPutInt, 1, 2)         # X2 = 1
  b.emitJumpLabel(gWam, opCall, lNoAtk, 3)
  gWam.emit(opPutValY, 0, 0)        # X0 = Qs
  gWam.emit(opDeallocate)
  b.emitJumpLabel(gWam, opExecute, lSafe, 1)

  # queens(Xs, Qs) :- perm(Xs, Qs), safe(Qs).
  b.bindLabel(gWam, lQueens)
  gWam.emit(opAllocate, 1)          # Y0 = Qs
  gWam.emit(opGetVarY, 0, 1)        # Y0 = Qs
  b.emitJumpLabel(gWam, opCall, lPerm, 2)
  gWam.emit(opPutValY, 0, 0)
  gWam.emit(opDeallocate)
  b.emitJumpLabel(gWam, opExecute, lSafe, 1)

  # Query: queens([1..N], Q), record(Q), fail
  b.bindLabel(gWam, lQuery)
  gWam.emit(opAllocate, 1)
  var domain: array[8, int32]
  for k in 0 ..< nQueens: domain[k] = k + 1
  emitIntList(gWam, cast[ptr UncheckedArray[int32]](addr domain[0]), nQueens, 0, 3)
  gWam.emit(opPutVarY, 0, 1)
  b.emitJumpLabel(gWam, opCall, lQueens, 2)
  gWam.emit(opPutValY, 0, 0)
  gWam.emit(opRecordSolution, 0)
  gWam.emit(opFail)

  if not b.link(gWam): return false
  gWam.resetRuntimeOnly()
  discard gWam.runWam(0)
  gWam.solCount == expectedSols

# Program 4: Graph 3-Coloring + Cut
proc runGraphColoringProgram*(): bool =
  var b: WamBuilder
  b.initBuilder(gWam)

  let lQuery = b.newLabel()
  let lColor = b.newLabel()
  let lCol2 = b.newLabel()
  let lCol3 = b.newLabel()
  let lSolve = b.newLabel()
  let lMemChk = b.newLabel()
  let lMem2 = b.newLabel()

  b.emitJumpLabel(gWam, opExecute, lQuery, 0)

  # color(red). color(green). color(blue).
  b.bindLabel(gWam, lColor)
  b.emitJumpLabel(gWam, opTryMeElse, lCol2)
  gWam.emit(opGetCon, ATOM_RED, 0)
  gWam.emit(opProceed)
  b.bindLabel(gWam, lCol2)
  b.emitJumpLabel(gWam, opRetryMeElse, lCol3)
  gWam.emit(opGetCon, ATOM_GREEN, 0)
  gWam.emit(opProceed)
  b.bindLabel(gWam, lCol3)
  gWam.emit(opTrustMe)
  gWam.emit(opGetCon, ATOM_BLUE, 0)
  gWam.emit(opProceed)

  # member_chk(X, [X|_]) :- !.
  # member_chk(X, [_|T]) :- member_chk(X, T).
  b.bindLabel(gWam, lMemChk)
  b.emitJumpLabel(gWam, opTryMeElse, lMem2)
  gWam.emit(opGetLis, 1)
  gWam.emit(opUnifyValX, 0)
  gWam.emit(opUnifyVoid, 1)
  gWam.emit(opNeckCut)
  gWam.emit(opProceed)
  b.bindLabel(gWam, lMem2)
  gWam.emit(opTrustMe)
  gWam.emit(opGetLis, 1)
  gWam.emit(opUnifyVoid, 1)
  gWam.emit(opUnifyVarX, 1)
  b.emitJumpLabel(gWam, opExecute, lMemChk, 2)

  # solve_graph(C0, C1, C2, C3, C4) for a 5-vertex wheel graph (hub C0 connected to C1..C4 cycle)
  b.bindLabel(gWam, lSolve)
  gWam.emit(opAllocate, 5)
  for i in 0'i32 ..< 5'i32:
    gWam.emit(opGetVarY, i, i)
  # color(C0)
  gWam.emit(opPutValY, 0, 0)
  b.emitJumpLabel(gWam, opCall, lColor, 1)
  # color(C1), C0 != C1
  gWam.emit(opPutValY, 1, 0)
  b.emitJumpLabel(gWam, opCall, lColor, 1)
  gWam.emit(opPutValY, 0, 0)
  gWam.emit(opPutValY, 1, 1)
  gWam.emit(opBuiltinNeq, 0, 1)
  # color(C2), C0 != C2, C1 != C2
  gWam.emit(opPutValY, 2, 0)
  b.emitJumpLabel(gWam, opCall, lColor, 1)
  gWam.emit(opPutValY, 0, 0)
  gWam.emit(opPutValY, 2, 1)
  gWam.emit(opBuiltinNeq, 0, 1)
  gWam.emit(opPutValY, 1, 0)
  gWam.emit(opPutValY, 2, 1)
  gWam.emit(opBuiltinNeq, 0, 1)
  # color(C3), C0 != C3, C2 != C3
  gWam.emit(opPutValY, 3, 0)
  b.emitJumpLabel(gWam, opCall, lColor, 1)
  gWam.emit(opPutValY, 0, 0)
  gWam.emit(opPutValY, 3, 1)
  gWam.emit(opBuiltinNeq, 0, 1)
  gWam.emit(opPutValY, 2, 0)
  gWam.emit(opPutValY, 3, 1)
  gWam.emit(opBuiltinNeq, 0, 1)
  # color(C4), C0 != C4, C3 != C4, C4 != C1
  gWam.emit(opPutValY, 4, 0)
  b.emitJumpLabel(gWam, opCall, lColor, 1)
  gWam.emit(opPutValY, 0, 0)
  gWam.emit(opPutValY, 4, 1)
  gWam.emit(opBuiltinNeq, 0, 1)
  gWam.emit(opPutValY, 3, 0)
  gWam.emit(opPutValY, 4, 1)
  gWam.emit(opBuiltinNeq, 0, 1)
  gWam.emit(opPutValY, 4, 0)
  gWam.emit(opPutValY, 1, 1)
  gWam.emit(opBuiltinNeq, 0, 1)

  # Also test member_chk with neck_cut: member_chk(C1, [red, green, blue])
  gWam.emit(opPutCon, ATOM_NIL, 1)
  gWam.emit(opPutLis, 2); gWam.emit(opUnifyCon, ATOM_BLUE);  gWam.emit(opUnifyValX, 1); gWam.emit(opPutValX, 2, 1)
  gWam.emit(opPutLis, 2); gWam.emit(opUnifyCon, ATOM_GREEN); gWam.emit(opUnifyValX, 1); gWam.emit(opPutValX, 2, 1)
  gWam.emit(opPutLis, 2); gWam.emit(opUnifyCon, ATOM_RED);   gWam.emit(opUnifyValX, 1); gWam.emit(opPutValX, 2, 1)
  gWam.emit(opPutValY, 1, 0)
  b.emitJumpLabel(gWam, opCall, lMemChk, 2)

  gWam.emit(opDeallocate)
  gWam.emit(opProceed)

  # Query: solve_graph(C0..C4), record pair(C0, C1) + C4, fail
  b.bindLabel(gWam, lQuery)
  gWam.emit(opAllocate, 5)
  for i in 0'i32 ..< 5'i32:
    gWam.emit(opPutVarY, i, i)
  b.emitJumpLabel(gWam, opCall, lSolve, 5)
  gWam.emit(opPutStr, FNC_PAIR2, 0)
  gWam.emit(opUnifyValY, 0)
  gWam.emit(opUnifyValY, 4)
  gWam.emit(opRecordSolution, 0)
  gWam.emit(opFail)

  if not b.link(gWam): return false
  gWam.resetRuntimeOnly()
  discard gWam.runWam(0)
  # Hub C0 has 3 choices; outer 4-cycle must 2-color with remaining 2 colors: 3 * 2 = 6 valid 3-colorings!
  gWam.solCount == 6'u32
