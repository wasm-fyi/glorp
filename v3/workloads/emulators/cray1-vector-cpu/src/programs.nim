# Real Cray-1 Vector Benchmarks:
#   1. Chained SAXPY/DAXPY strip-mined loop (512 elements across 8x64 chunks)
#   2. Sparse Vector Mask-Compress & Mask-Merge Filter (256 elements)
#   3. Strided 2D Gather-Stencil with 16-bank conflicts & FMA chaining (32x32 grid)
#   4. Chained Vector Dot-Product & Reduction with B/T register bank saves

import cray_arch, chaining

proc insn(op: CrayOpcode, dst = 0, src1 = 0, src2 = 0, imm: int32 = 0'i32): CrayInsn {.inline.} =
  CrayInsn(op: op, dst: uint8(dst), src1: uint8(src1), src2: uint8(src2), imm: imm)

proc seedMemory*(cpu: var CrayCpu) =
  var rng = 0x5EED1234'u32
  for i in 0 ..< CRAY_MEM_WORDS:
    rng = rng * 1664525'u32 + 1013904223'u32
    # Keep values bounded in [-512, 511] so FMA relaxed_madd stays in exact f32 integer range
    let v = int64(int32(rng shr 22) - 512'i32)
    cpu.mem[i] = uint64(v)

# Program 1: Strip-mined SAXPY Chained Vector Loop (512 elements: Y[i] = S0 * X[i] + Y[i])
# Memory layout: X at 0..511, Y at 1024..1535
proc runSaxpyBench*(cpu: var CrayCpu) =
  var prog: array[24, CrayInsn]
  var n = 0
  # A0 = X base (0), A1 = Y base (1024), A2 = stride (1), A3 = chunk step (64), A4 = loop count (8)
  prog[n] = insn(opSetA, dst = 0, imm = 0); n += 1
  prog[n] = insn(opSetA, dst = 1, imm = 1024); n += 1
  prog[n] = insn(opSetA, dst = 2, imm = 1); n += 1
  prog[n] = insn(opSetA, dst = 3, imm = 64); n += 1
  prog[n] = insn(opSetA, dst = 4, imm = 8); n += 1
  prog[n] = insn(opSetA, dst = 5, imm = 64); n += 1
  prog[n] = insn(opSetVL, src1 = 5); n += 1
  prog[n] = insn(opSetS, dst = 0, imm = 7); n += 1   # alpha = 7
  prog[n] = insn(opStoreB, src1 = 4, imm = 0); n += 1 # Save loop count in B0
  prog[n] = insn(opStoreT, src1 = 0, imm = 0); n += 1 # Save alpha in T0

  let loopPc = int32(n)
  # Load X -> V1, Load Y -> V2, Chained V3 = S0 * V1 + V2, Store V3 -> Y
  prog[n] = insn(opVLoadStride, dst = 1, src1 = 0, src2 = 2); n += 1
  prog[n] = insn(opVLoadStride, dst = 2, src1 = 1, src2 = 2); n += 1
  prog[n] = insn(opVMaddS, dst = 3, src1 = 1, src2 = 2, imm = 0); n += 1
  prog[n] = insn(opVStoreStride, dst = 3, src1 = 1, src2 = 2); n += 1
  prog[n] = insn(opAddA, dst = 0, src1 = 0, src2 = 3); n += 1
  prog[n] = insn(opAddA, dst = 1, src1 = 1, src2 = 3); n += 1
  prog[n] = insn(opLoopDecNZ, dst = 4, imm = loopPc); n += 1
  prog[n] = insn(opHalt); n += 1

  runCrayProgram(cpu, cast[ptr UncheckedArray[CrayInsn]](addr prog[0]), int32(n))

# Program 2: Sparse Vector Mask-Compress & Mask-Merge Filter
# Reads 4 x 64-element chunks from [2048..2303], filters > S1 (threshold 64),
# merges with baseline V0 via VM, compresses active elements via relaxed_swizzle,
# stores compacted elements to [3072..], and writes total active count to Mem[4000].
proc runSparseCompressBench*(cpu: var CrayCpu) =
  var prog: array[32, CrayInsn]
  var n = 0
  prog[n] = insn(opSetA, dst = 0, imm = 2048); n += 1 # src base
  prog[n] = insn(opSetA, dst = 1, imm = 3072); n += 1 # dst base
  prog[n] = insn(opSetA, dst = 2, imm = 1); n += 1    # stride 1
  prog[n] = insn(opSetA, dst = 3, imm = 64); n += 1   # step 64
  prog[n] = insn(opSetA, dst = 4, imm = 4); n += 1    # 4 chunks = 256 elements
  prog[n] = insn(opSetA, dst = 5, imm = 64); n += 1
  prog[n] = insn(opSetVL, src1 = 5); n += 1
  prog[n] = insn(opSetS, dst = 1, imm = 64); n += 1   # threshold = 64
  prog[n] = insn(opSetS, dst = 2, imm = 3); n += 1    # scale = 3
  prog[n] = insn(opSetA, dst = 7, imm = 4000); n += 1 # accumulator mem slot

  # Load constant mask fallback vector V0 from mem[4096..4159]
  prog[n] = insn(opSetA, dst = 6, imm = 4096); n += 1
  prog[n] = insn(opVLoadStride, dst = 0, src1 = 6, src2 = 2); n += 1

  let loopPc = int32(n)
  prog[n] = insn(opSetA, dst = 5, imm = 64); n += 1
  prog[n] = insn(opSetVL, src1 = 5); n += 1
  prog[n] = insn(opVLoadStride, dst = 1, src1 = 0, src2 = 2); n += 1
  prog[n] = insn(opVTestGtS, src1 = 1, src2 = 1); n += 1             # VM = (V1 > 64)
  prog[n] = insn(opVMaddS, dst = 2, src1 = 1, src2 = 0, imm = 2); n += 1 # V2 = 3*V1 + V0
  prog[n] = insn(opVMerge, dst = 3, src1 = 2, src2 = 1); n += 1      # V3 = VM ? V2 : V1
  prog[n] = insn(opVIota, dst = 4); n += 1                           # V4 = prefix indices
  prog[n] = insn(opVAdd, dst = 5, src1 = 3, src2 = 4); n += 1        # V5 = V3 + iota
  prog[n] = insn(opVCompress, dst = 6, src1 = 5, src2 = 6); n += 1   # V6 = compress(V5, VM), A6 = cnt
  let skipStorePc = int32(n) + 4'i32
  prog[n] = insn(opBranchZ, dst = 6, imm = skipStorePc); n += 1
  prog[n] = insn(opSetVL, src1 = 6); n += 1                          # VL = compressed count
  prog[n] = insn(opVStoreStride, dst = 6, src1 = 1, src2 = 2); n += 1
  prog[n] = insn(opAddA, dst = 1, src1 = 1, src2 = 6); n += 1        # dst += A6
  prog[n] = insn(opAddA, dst = 0, src1 = 0, src2 = 3); n += 1        # src += 64
  prog[n] = insn(opLoopDecNZ, dst = 4, imm = loopPc); n += 1
  prog[n] = insn(opSetS, dst = 3, imm = 1); n += 1
  prog[n] = insn(opAddMemS, src1 = 7, src2 = 3); n += 1
  prog[n] = insn(opHalt); n += 1

  runCrayProgram(cpu, cast[ptr UncheckedArray[CrayInsn]](addr prog[0]), int32(n))

# Program 3: Strided 2D Gather-Stencil on 32x32 Grid at [6144..7167] -> Output [8192..9215]
# Uses non-unit stride column load (stride=32), index gather, and chained FMA stencil!
proc runGatherStencilBench*(cpu: var CrayCpu) =
  # Setup gather index offsets in mem[5000..5031]: non-linear permutation within 32x32 grid
  for k in 0 ..< 32:
    cpu.mem[5000 + k] = uint64(((k * 7 + 3) and 31) * 32 + ((k * 5 + 1) and 31))

  var prog: array[32, CrayInsn]
  var n = 0
  prog[n] = insn(opSetA, dst = 0, imm = 6144); n += 1  # grid base
  prog[n] = insn(opSetA, dst = 1, imm = 8192); n += 1  # out base
  prog[n] = insn(opSetA, dst = 2, imm = 1); n += 1     # unit stride
  prog[n] = insn(opSetA, dst = 3, imm = 32); n += 1    # row stride = 32 (non-unit!)
  prog[n] = insn(opSetA, dst = 4, imm = 32); n += 1    # 32 columns/rows
  prog[n] = insn(opSetA, dst = 5, imm = 32); n += 1
  prog[n] = insn(opSetVL, src1 = 5); n += 1            # VL = 32
  prog[n] = insn(opSetS, dst = 0, imm = 4); n += 1     # center weight = 4
  prog[n] = insn(opSetS, dst = 1, imm = -1); n += 1    # neighbor weight = -1

  # Load gather index vector V7 from mem[5000]
  prog[n] = insn(opSetA, dst = 6, imm = 5000); n += 1
  prog[n] = insn(opVLoadStride, dst = 7, src1 = 6, src2 = 2); n += 1

  let loopPc = int32(n)
  # Load column with stride 32 (exercises 16-bank conflicts!), gather permuted neighbors,
  # chain V2 = (-1)*V1 + V0, chain V3 = 4*V0 + V2, store with unit stride.
  prog[n] = insn(opVLoadStride, dst = 0, src1 = 0, src2 = 3); n += 1
  prog[n] = insn(opVGatherIdx, dst = 1, src1 = 0, src2 = 7); n += 1
  prog[n] = insn(opVMaddS, dst = 2, src1 = 1, src2 = 0, imm = 1); n += 1
  prog[n] = insn(opVMaddS, dst = 3, src1 = 0, src2 = 2, imm = 0); n += 1
  prog[n] = insn(opVStoreStride, dst = 3, src1 = 1, src2 = 2); n += 1
  prog[n] = insn(opAddA, dst = 0, src1 = 0, src2 = 2); n += 1 # next column (+1)
  prog[n] = insn(opAddA, dst = 1, src1 = 1, src2 = 3); n += 1 # next output row (+32)
  prog[n] = insn(opLoopDecNZ, dst = 4, imm = loopPc); n += 1
  prog[n] = insn(opHalt); n += 1

  runCrayProgram(cpu, cast[ptr UncheckedArray[CrayInsn]](addr prog[0]), int32(n))

# Program 4: Chained Vector Dot-Product & Bitwise/Shift Reduction (256 elements)
proc runChainedReductionBench*(cpu: var CrayCpu) =
  var prog: array[28, CrayInsn]
  var n = 0
  prog[n] = insn(opLoadT, dst = 0, imm = 0); n += 1    # Restore alpha from T0
  prog[n] = insn(opSetA, dst = 0, imm = 1024); n += 1  # SAXPY output Y
  prog[n] = insn(opSetA, dst = 1, imm = 8192); n += 1  # Stencil output
  prog[n] = insn(opSetA, dst = 2, imm = 1); n += 1
  prog[n] = insn(opSetA, dst = 3, imm = 64); n += 1
  prog[n] = insn(opSetA, dst = 4, imm = 4); n += 1     # 4 chunks
  prog[n] = insn(opSetA, dst = 5, imm = 64); n += 1
  prog[n] = insn(opSetVL, src1 = 5); n += 1
  prog[n] = insn(opSetA, dst = 6, imm = 2); n += 1     # shift amount = 2
  prog[n] = insn(opSetS, dst = 5, imm = 0); n += 1     # global accumulator S5
  prog[n] = insn(opSetA, dst = 7, imm = 10000); n += 1 # result word

  let loopPc = int32(n)
  prog[n] = insn(opVLoadStride, dst = 0, src1 = 0, src2 = 2); n += 1
  prog[n] = insn(opVLoadStride, dst = 1, src1 = 1, src2 = 2); n += 1
  prog[n] = insn(opVShiftR, dst = 2, src1 = 0, src2 = 6); n += 1
  prog[n] = insn(opVXor, dst = 3, src1 = 2, src2 = 1); n += 1
  prog[n] = insn(opVSub, dst = 4, src1 = 0, src2 = 1); n += 1
  prog[n] = insn(opVAnd, dst = 5, src1 = 3, src2 = 4); n += 1
  prog[n] = insn(opVReduceSum, dst = 6, src1 = 5); n += 1
  prog[n] = insn(opAddS, dst = 5, src1 = 5, src2 = 6); n += 1
  prog[n] = insn(opAddA, dst = 0, src1 = 0, src2 = 3); n += 1
  prog[n] = insn(opAddA, dst = 1, src1 = 1, src2 = 3); n += 1
  prog[n] = insn(opLoopDecNZ, dst = 4, imm = loopPc); n += 1
  prog[n] = insn(opStoreT, src1 = 5, imm = 1); n += 1
  prog[n] = insn(opAddMemS, src1 = 7, src2 = 5); n += 1
  prog[n] = insn(opHalt); n += 1

  runCrayProgram(cpu, cast[ptr UncheckedArray[CrayInsn]](addr prog[0]), int32(n))
