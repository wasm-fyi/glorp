import array_desc
import vm

proc glorp_heap_reset() {.importc.}

var gVm: AplVM

proc fnvMix(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc hashTopArray(d: ptr ArrayDesc; h: var uint64) =
  h = fnvMix(h, uint64(d.rank))
  h = fnvMix(h, uint64(d.totalLen))
  var c: ArrayDesc
  if makeContiguous(d, c):
    if c.dtype == dtF64:
      for i in 0 ..< c.totalLen:
        h = fnvMix(h, cast[uint64](gF64Slab[c.dataOff + i]))
    else:
      for i in 0 ..< c.totalLen:
        h = fnvMix(h, uint64(cast[uint32](gI32Slab[c.dataOff + i])))

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  resetSlabs()
  vmInit(gVm)
  var h = 14695981039346656037'u64

  # Program 1: 12x12 Outer Product multiplication table -> row prefix scan (*\ / +\) -> max fold
  let prog1 = [
    Insn(op: opIotaF64, imm0: 12, flt: 1.0),
    Insn(op: opDup),
    Insn(op: opOuter, imm0: 2),       # 12x12 multiplication table
    Insn(op: opDup),
    Insn(op: opScanLast, imm0: 0),    # +\ along columns
    Insn(op: opFoldLast, imm0: 4),    # max/ per row
    Insn(op: opFoldLast, imm0: 0),    # +/ total
    Insn(op: opSwap),
    Insn(op: opFoldLast, imm0: 0)     # +/ per row of mult table
  ]
  if not runProgram(gVm, prog1): return 0xDEAD0001'u64
  hashTopArray(addr gVm.stack[gVm.sp - 1], h)
  hashTopArray(addr gVm.stack[gVm.sp - 2], h)
  # Sum of 1..12 = 78; sum of 12x12 mult table = 78*78 = 6084
  let s1 = gF64Slab[gVm.stack[gVm.sp - 2].dataOff]
  if int32(s1) != 6084: return 0xDEAD0002'u64

  # Program 2: Rank-3 tensor (6x8x16) transpose, affine transform, fold, and grade-up
  resetSlabs()
  vmInit(gVm)
  let prog2 = [
    Insn(op: opIotaF64, imm0: 768, flt: 1.0),
    Insn(op: opReshape, imm0: 3, imm1: 6, imm2: 8, imm3: 16),
    Insn(op: opTranspose),            # 16x8x6
    Insn(op: opPushScalarF64, flt: 0.25),
    Insn(op: opBinop, imm0: 2),       # * 0.25
    Insn(op: opPushScalarF64, flt: 3.5),
    Insn(op: opBinop, imm0: 1),       # - 3.5
    Insn(op: opFoldLast, imm0: 0),    # 16x8
    Insn(op: opDup),
    Insn(op: opGradeUp),              # grade-up of 16 rows
    Insn(op: opSwap),
    Insn(op: opFoldLast, imm0: 0)     # 16
  ]
  if not runProgram(gVm, prog2): return 0xDEAD0003'u64
  hashTopArray(addr gVm.stack[gVm.sp - 1], h)
  hashTopArray(addr gVm.stack[gVm.sp - 2], h)

  # Program 3: 16x24 +.x 24x16 SIMD128 f64x2 matrix multiplication
  resetSlabs()
  vmInit(gVm)
  let prog3 = [
    Insn(op: opIotaF64, imm0: 384, flt: 0.5),
    Insn(op: opReshape, imm0: 2, imm1: 16, imm2: 24),
    Insn(op: opIotaF64, imm0: 384, flt: -12.0),
    Insn(op: opReshape, imm0: 2, imm1: 24, imm2: 16),
    Insn(op: opInnerMatmul),          # 16x16
    Insn(op: opDup),
    Insn(op: opTranspose),
    Insn(op: opBinop, imm0: 0),       # C + C^T
    Insn(op: opFoldLast, imm0: 0),
    Insn(op: opFoldLast, imm0: 0)
  ]
  if not runProgram(gVm, prog3): return 0xDEAD0004'u64
  hashTopArray(addr gVm.stack[gVm.sp - 1], h)

  # Program 4: Integer i32x4 SIMD pipeline: iota(512) -> 32x16 -> +\ scan -> +/ fold
  resetSlabs()
  vmInit(gVm)
  let prog4 = [
    Insn(op: opIotaI32, imm0: 512, imm1: 1),
    Insn(op: opReshape, imm0: 2, imm1: 32, imm2: 16),
    Insn(op: opDup),
    Insn(op: opFoldLast, imm0: 0),    # 32 row sums
    Insn(op: opFoldLast, imm0: 0),    # total = 512*513/2 = 131328
    Insn(op: opSwap),
    Insn(op: opScanLast, imm0: 0),    # 32x16 prefix scan
    Insn(op: opFoldLast, imm0: 4)     # max/ per row
  ]
  if not runProgram(gVm, prog4): return 0xDEAD0005'u64
  let totalI32 = gI32Slab[gVm.stack[gVm.sp - 2].dataOff]
  if totalI32 != 131328'i32: return 0xDEAD0006'u64
  hashTopArray(addr gVm.stack[gVm.sp - 1], h)
  hashTopArray(addr gVm.stack[gVm.sp - 2], h)

  h = fnvMix(h, gVm.opsExecuted)
  result = h
