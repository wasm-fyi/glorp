{.push checks: off.}

import ir, vm, programs

proc glorp_heap_reset() {.importc: "glorp_heap_reset", header: "glorp_shim.h".}

var g_prog: IrProgram
var g_vmOpt: VmState
var g_vmRef: VmState

proc fnv1a64(hIn: uint64, data: openArray[uint8]): uint64 {.inline.} =
  var h = hIn
  for i in 0 ..< data.len:
    h = (h xor uint64(data[i])) * 1099511628211'u64
  h

proc fnv1aU64(hIn: uint64, v: uint64): uint64 {.inline.} =
  var h = hIn
  for b in 0 ..< 8:
    h = (h xor ((v shr uint64(b * 8)) and 0xff'u64)) * 1099511628211'u64
  h

proc verifyProgram(src: string, input: openArray[uint8], checkRef: bool, h: var uint64): bool =
  if not compileBf(src, g_prog):
    return false
  resetVm(g_vmOpt)
  if not execIr(g_vmOpt, g_prog, input):
    return false

  if checkRef:
    resetVm(g_vmRef)
    if not execBaseline(g_vmRef, src, input):
      return false
    if g_vmOpt.outLen != g_vmRef.outLen:
      return false
    for i in 0 ..< g_vmOpt.outLen:
      if g_vmOpt.outBuf[i] != g_vmRef.outBuf[i]:
        return false
    for i in 0 ..< TAPE_SIZE:
      if g_vmOpt.tape[i] != g_vmRef.tape[i]:
        return false

  h = fnv1a64(h, g_vmOpt.outBuf.toOpenArray(0, g_vmOpt.outLen - 1))
  h = fnv1aU64(h, uint64(g_prog.len))
  h = fnv1aU64(h, uint64(g_prog.fusedLoops))
  h = fnv1aU64(h, uint64(g_vmOpt.dp))
  # Mix non-zero tape cells
  for i in 0 ..< TAPE_SIZE:
    if g_vmOpt.tape[i] != 0'u8:
      h = fnv1aU64(h, uint64(i) or (uint64(g_vmOpt.tape[i]) shl 16))
  true

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()

  var h: uint64 = 14695981039346656037'u64
  var emptyIn: array[0, uint8]
  var cipherIn: array[24, uint8]
  for i in 0 ..< 24:
    cipherIn[i] = uint8((i * 19 + 37) and 0x7F)

  if not verifyProgram(BF_HELLO, emptyIn, true, h): return 0
  if g_vmOpt.outLen != 13: return 0

  if not verifyProgram(BF_SIERPINSKI, emptyIn, true, h): return 0
  if g_vmOpt.outLen == 0: return 0

  if not verifyProgram(BF_CIPHER, cipherIn, true, h): return 0
  if g_vmOpt.outLen != 10: return 0

  if not verifyProgram(BF_SQUARES, emptyIn, false, h): return 0
  if g_vmOpt.outLen == 0: return 0

  if g_prog.fusedLoops == 0: return 0
  h
