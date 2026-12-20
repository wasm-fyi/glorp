import sym_ast
import explorer

proc glorp_heap_reset() {.importc, cdecl.}

var gPool: SymPool

proc emit(p: var TargetProg, op: ProgOp, dst: int32 = 0, a: int32 = 0, b: int32 = 0, imm: int32 = 0) =
  p.insts[p.len] = ProgInst(op: op, dst: dst, a: a, b: b, imm: imm)
  p.len += 1

# Program 1: Packet header offset + length bounds overflow (reachable panic + infeasible branch)
proc buildPacketParserProg(): TargetProg =
  var p: TargetProg
  p.numInputs = 3
  p.emit(opSymInput, 0, 0) # r0 = hdr_len
  p.emit(opSymInput, 1, 1) # r1 = payload_len
  p.emit(opSymInput, 2, 2) # r2 = magic
  p.emit(opConst, 3, 0, 0, 4)
  p.emit(opCmpLt, 4, 0, 3) # hdr_len < 4?
  p.emit(opBrIf, 0, 4, 0, 15) # -> halt
  p.emit(opConst, 5, 0, 0, 64)
  p.emit(opCmpLe, 6, 0, 5) # assert hdr_len <= 64? if false jump halt
  p.emit(opBrIf, 0, 6, 0, 10)
  p.emit(opJump, 0, 0, 0, 15)
  # idx 10: compute total = hdr_len + payload_len
  p.emit(opAdd, 7, 0, 1)
  p.emit(opConst, 8, 0, 0, 128)
  p.emit(opCmpLt, 9, 7, 8) # assert total < 128 (PANIC when hdr_len in [4..64], payload_len large!)
  p.emit(opAssert, 0, 9, 0, 101)
  p.emit(opHalt)
  p.emit(opHalt) # idx 15
  p

# Program 2: Contradictory branch pruning + off-by-one array index panic
proc buildArrayBoundsClean(): TargetProg =
  var p: TargetProg
  p.numInputs = 2
  p.emit(opSymInput, 0, 0) # r0 = idx
  p.emit(opSymInput, 1, 1) # r1 = n
  p.emit(opConst, 2, 0, 0, 0)
  p.emit(opCmpLt, 3, 0, 2) # idx < 0 -> halt
  p.emit(opBrIf, 0, 3, 0, 15)
  p.emit(opConst, 4, 0, 0, 16)
  p.emit(opCmpLe, 5, 0, 4) # idx <= 16 (off-by-one!)
  p.emit(opBrIf, 0, 5, 0, 9)
  p.emit(opJump, 0, 0, 0, 15)
  # idx 9: infeasible branch 20 < idx
  p.emit(opConst, 6, 0, 0, 20)
  p.emit(opCmpLt, 7, 6, 0)
  p.emit(opBrIf, 0, 7, 0, 14)
  # idx 12: assert idx < 16 -> fails when idx == 16!
  p.emit(opCmpLt, 8, 0, 4)
  p.emit(opAssert, 0, 8, 0, 202)
  p.emit(opPanic, 0, 0, 0, 203) # idx 14 (unreachable!)
  p.emit(opHalt) # idx 15
  p

# Program 3: State machine access check with multi-variable constraint
proc buildAuthMachineProg(): TargetProg =
  var p: TargetProg
  p.numInputs = 3
  p.emit(opSymInput, 0, 0) # role
  p.emit(opSymInput, 1, 1) # token
  p.emit(opSymInput, 2, 2) # flag
  p.emit(opConst, 3, 0, 0, 7)
  p.emit(opCmpEq, 4, 0, 3) # role == 7
  p.emit(opBrIf, 0, 4, 0, 7)
  p.emit(opHalt)
  # idx 7: token + flag == 42
  p.emit(opAdd, 5, 1, 2)
  p.emit(opConst, 6, 0, 0, 42)
  p.emit(opCmpEq, 7, 5, 6)
  p.emit(opBrIf, 0, 7, 0, 12)
  p.emit(opHalt)
  # idx 12: token > 10 and flag > 20 -> reachable panic!
  p.emit(opConst, 8, 0, 0, 10)
  p.emit(opCmpLt, 9, 8, 1)
  p.emit(opBrIf, 0, 9, 0, 16)
  p.emit(opHalt)
  p.emit(opConst, 10, 0, 0, 20)
  p.emit(opCmpLt, 11, 10, 2)
  p.emit(opBrIf, 0, 11, 0, 20)
  p.emit(opHalt)
  p.emit(opPanic, 0, 0, 0, 303) # idx 20
  p

proc fnvMix(h: uint64, v: uint64): uint64 =
  (h xor v) * 1099511628211'u64

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  var h: uint64 = 14695981039346656037'u64

  let p1 = buildPacketParserProg()
  let p2 = buildArrayBoundsClean()
  let p3 = buildAuthMachineProg()

  for prog in [p1, p2, p3]:
    let st = exploreProgram(prog, gPool, 24)
    h = fnvMix(h, uint64(st.pathsExplored))
    h = fnvMix(h, uint64(st.branchesPruned))
    h = fnvMix(h, uint64(st.panicsFound))
    h = fnvMix(h, uint64(st.verifiedCounterexamples))
    h = fnvMix(h, st.modelChecksum)

  h
