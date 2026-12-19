## Entry point for rdoq-trellis-quantization (Nim + clang relaxed-simd + Wasm3 exceptions/call_ref + xxHash).

import dct8x8
import rdoq_viterbi

proc glorp_heap_reset() {.importc, cdecl.}
proc glorp_malloc(sz: csize_t): pointer {.importc, cdecl.}
proc XXH64(input: pointer; length: csize_t; seed: uint64): uint64 {.importc, cdecl.}

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc mix64(h: uint64; v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc synthResidualBlock(blk: ptr UncheckedArray[int16]; blkIdx: int32; rng: var uint64) =
  let kind = blkIdx and 3
  for y in 0 ..< 8:
    for x in 0 ..< 8:
      let n = int32(splitmix64(rng) and 31'u64) - 16'i32
      var v = 0'i32
      case kind
      of 0:
        # Smooth ramp + subtle dither (tests zero-CBF skip & near-threshold trellis)
        v = (x * 5 + y * 3 - 24) + (n shr 2)
      of 1:
        # Sharp diagonal edge residual
        v = (if (x + y) >= 7: 72 else: -64) + n
      of 2:
        # High-frequency foliage/checkerboard texture
        let alt = if ((x xor y) and 1) == 0: 44 else: -44
        v = alt + (x - 3) * 7 + n
      else:
        # Low-energy motion residual (triggers zero-CBF exception path at high QP)
        v = ((x - y) * 2) + (n shr 3)
      blk[y * 8 + x] = int16(v)

proc benchmark*(): uint64 {.exportc, cdecl.} =
  glorp_heap_reset()

  let srcBlk = cast[ptr UncheckedArray[int16]](glorp_malloc(64 * 2))
  let dctCoeff = cast[ptr UncheckedArray[int32]](glorp_malloc(64 * 4))
  let qTrellis = cast[ptr UncheckedArray[int32]](glorp_malloc(64 * 4))
  let qDz = cast[ptr UncheckedArray[int32]](glorp_malloc(64 * 4))
  let reconCoeff = cast[ptr UncheckedArray[int32]](glorp_malloc(64 * 4))
  let reconPix = cast[ptr UncheckedArray[int16]](glorp_malloc(64 * 2))
  let dzPix = cast[ptr UncheckedArray[int16]](glorp_malloc(64 * 2))

  let qps: array[6, int32] = [18'i32, 22, 27, 32, 37, 48] # includes 48 to exercise QP-clamp exception!
  var rng = 0x52444f51_56495433'u64
  var h = 14695981039346656037'u64
  var zeroSkips = 0'i32
  var totalNnzTrellis = 0'i32
  var totalNnzDz = 0'i32

  for b in 0 ..< 96:
    synthResidualBlock(srcBlk, int32(b), rng)
    let act = rdoq_activity8x8_rsimd(srcBlk)
    forwardDct8x8(srcBlk, dctCoeff)

    let qp = qps[b mod 6]
    let mode = int32(b mod 3)

    # Guarded Wasm 3.0 trellis call (catches $rdoq_qp_clamp and $rdoq_all_zero)
    let nnzT = rdoq_run_trellis_guarded(dctCoeff, qTrellis, qp, mode)
    if nnzT < 0:
      zeroSkips += 1
      for i in 0 ..< 64:
        qTrellis[i] = 0
        reconCoeff[i] = 0
    else:
      totalNnzTrellis += nnzT
      let effQp = if qp > 46: 26'i32 else: qp
      let (_, inv, _, iqs) = quantStepShift(effQp)
      for i in 0 ..< 64:
        reconCoeff[i] = (qTrellis[i] * inv) shl iqs

    inverseDct8x8(reconCoeff, reconPix)
    let sseTrellis = rdoq_sse8x8_rsimd(srcBlk, reconPix)

    # Baseline Deadzone pass for rate-distortion comparison
    let effQp = if qp > 46: 26'i32 else: qp
    let dzRes = deadzoneQuant8x8(dctCoeff, qDz, reconCoeff, effQp, mode)
    totalNnzDz += dzRes.nnz
    inverseDct8x8(reconCoeff, dzPix)
    let sseDz = rdoq_sse8x8_rsimd(srcBlk, dzPix)

    let blockHash = XXH64(qTrellis, 64 * 4, uint64(b))
    h = mix64(h, blockHash)
    h = mix64(h, uint64(act))
    h = mix64(h, uint64(sseTrellis))
    h = mix64(h, uint64(sseDz))
    h = mix64(h, uint64(nnzT and 0xffff'i32))

  h = mix64(h, uint64(zeroSkips))
  h = mix64(h, uint64(totalNnzTrellis))
  h = mix64(h, uint64(totalNnzDz))
  h
