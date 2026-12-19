import std/math
import fp16

proc glorpHeapReset() {.importc: "glorp_heap_reset", cdecl.}
proc dqXxh64(data: pointer, length: csize_t, seed: uint64): uint64 {.importc: "dq_xxh64", cdecl.}
proc dqInt4Gemv(packedW: ptr uint8, scalesFp16: ptr uint16, zerosU8: ptr uint8,
                x: ptr float32, y: ptr float32, rows, cols, groupSize: int32) {.importc: "dq_int4_gemv", cdecl.}

proc splitmix64(state: var uint64): uint64 =
  state += 0x9E3779B97F4A7C15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

proc mix64(h, v: uint64): uint64 =
  (h xor v) * 1099511628211'u64

proc synthWeightMatrix(rows, cols: int32, scale: float32, seed: uint64): seq[float32] =
  var rng = seed
  var w = newSeq[float32](int(rows * cols))
  for r in 0 ..< int(rows):
    for c in 0 ..< int(cols):
      let u = float32(splitmix64(rng) and 0xFFFF'u64) / 65535.0'f32 - 0.5'f32
      let wave = sin(0.19'f32 * float32(r + 1) - 0.23'f32 * float32(c + 1))
      # Group-dependent bias to exercise asymmetric zero-points genuinely
      let grpBias = float32(((r + (c div 32)) mod 5) - 2) * 0.14'f32
      w[r * int(cols) + c] = grpBias + scale * (0.6'f32 * wave + 0.8'f32 * u)
  w

proc runWorkload(): uint64 =
  const
    Hidden = 256'i32
    Inter = 384'i32
    GroupSize = 32'i32
    Tokens = 10'i32

  let fGate = synthWeightMatrix(Inter, Hidden, 0.28'f32, 0x1111AAAA2222BBBB'u64)
  let fUp   = synthWeightMatrix(Inter, Hidden, 0.26'f32, 0x3333CCCC4444DDDD'u64)
  let fDown = synthWeightMatrix(Hidden, Inter, 0.24'f32, 0x5555EEEE6666FFFF'u64)

  let qGate = quantizeInt4Groupwise(fGate, Inter, Hidden, GroupSize)
  let qUp   = quantizeInt4Groupwise(fUp, Inter, Hidden, GroupSize)
  let qDown = quantizeInt4Groupwise(fDown, Hidden, Inter, GroupSize)

  var digest = 0xCBF29CE484222325'u64
  digest = mix64(digest, dqXxh64(unsafeAddr qGate.packedW[0], csize_t(qGate.packedW.len), 0x101'u64))
  digest = mix64(digest, dqXxh64(unsafeAddr qUp.scalesFp16[0], csize_t(qUp.scalesFp16.len * 2), 0x202'u64))
  digest = mix64(digest, dqXxh64(unsafeAddr qDown.zerosU8[0], csize_t(qDown.zerosU8.len), 0x303'u64))

  var x = newSeq[float32](int(Hidden))
  var gateOut = newSeq[float32](int(Inter))
  var upOut = newSeq[float32](int(Inter))
  var swiglu = newSeq[float32](int(Inter))
  var downOut = newSeq[float32](int(Hidden))
  var qOut = newSeq[int64](int(Hidden))

  var rng = 0xDEAD1234BEEF5678'u64
  for t in 0 ..< int(Tokens):
    for i in 0 ..< int(Hidden):
      let u = float32(splitmix64(rng) and 0xFFFF'u64) / 65535.0'f32 - 0.5'f32
      x[i] = 0.7'f32 * cos(0.13'f32 * float32(t + 1) + 0.17'f32 * float32(i + 1)) + 0.4'f32 * u

    dqInt4Gemv(unsafeAddr qGate.packedW[0], unsafeAddr qGate.scalesFp16[0], unsafeAddr qGate.zerosU8[0],
               unsafeAddr x[0], unsafeAddr gateOut[0], Inter, Hidden, GroupSize)
    dqInt4Gemv(unsafeAddr qUp.packedW[0], unsafeAddr qUp.scalesFp16[0], unsafeAddr qUp.zerosU8[0],
               unsafeAddr x[0], unsafeAddr upOut[0], Inter, Hidden, GroupSize)

    for j in 0 ..< int(Inter):
      let g = gateOut[j]
      let sig = if g >= 0.0'f32: 1.0'f32 / (1.0'f32 + exp(-g))
                else: (let eg = exp(g); eg / (1.0'f32 + eg))
      swiglu[j] = (g * sig) * upOut[j]

    dqInt4Gemv(unsafeAddr qDown.packedW[0], unsafeAddr qDown.scalesFp16[0], unsafeAddr qDown.zerosU8[0],
               unsafeAddr swiglu[0], unsafeAddr downOut[0], Hidden, Inter, GroupSize)

    for i in 0 ..< int(Hidden):
      let residual = x[i] + 0.25'f32 * downOut[i]
      qOut[i] = int64(residual * 10000.0'f32)
    digest = mix64(digest, dqXxh64(unsafeAddr qOut[0], csize_t(qOut.len * sizeof(int64)), uint64(t + 1)))

  digest

proc benchmark*(): uint64 {.exportc.} =
  glorpHeapReset()
  runWorkload()
