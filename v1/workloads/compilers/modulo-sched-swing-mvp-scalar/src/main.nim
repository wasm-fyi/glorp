{.push checks: off.}

import ddg
import sms

type
  KernelBuilder = proc(g: var LoopDDG, seed: int32) {.nimcall.}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

# Kernel 0: 4-tap FIR filter (pure DAG, ResMII driven)
proc buildFir4(g: var LoopDDG, seed: int32) =
  initDDG(g)
  let x0 = addNode(g, loLoadA, -1, 0, -1, 0, 0)
  let x1 = addNode(g, loLoadA, -1, 0, -1, 0, 1)
  let x2 = addNode(g, loLoadA, -1, 0, -1, 0, 2)
  let x3 = addNode(g, loLoadA, -1, 0, -1, 0, 3)
  let c0 = addNode(g, loConst, -1, 0, -1, 0, (seed and 7) + 3)
  let c1 = addNode(g, loConst, -1, 0, -1, 0, ((seed shr 3) and 7) + 5)
  let m0 = addNode(g, loMul, x0, 0, c0, 0, 0)
  let m1 = addNode(g, loMul, x1, 0, c1, 0, 0)
  let m2 = addNode(g, loMul, x2, 0, c0, 0, 0)
  let m3 = addNode(g, loMul, x3, 0, c1, 0, 0)
  let s0 = addNode(g, loAdd, m0, 0, m1, 0, 0)
  let s1 = addNode(g, loAdd, m2, 0, m3, 0, 0)
  let s2 = addNode(g, loAdd, s0, 0, s1, 0, 0)
  discard addNode(g, loStoreOut, s2, 0, -1, 0, 0)

# Kernel 1: 2nd-order IIR feedback biquad (recurrence cycle distance=1 & 2)
proc buildIirFeedback(g: var LoopDDG, seed: int32) =
  initDDG(g)
  let x = addNode(g, loLoadA, -1, 0, -1, 0, 0)
  let k1 = addNode(g, loConst, -1, 0, -1, 0, (seed and 3) + 2)
  let k2 = addNode(g, loConst, -1, 0, -1, 0, 1)
  # Placeholder self-loop nodes built via extra recurrence edge
  let fb = addNode(g, loAdd, x, 0, -1, 0, 11)
  let shifted = addNode(g, loShr, fb, 0, k2, 0, 0)
  let scaled = addNode(g, loMul, shifted, 0, k1, 0, 0)
  let y = addNode(g, loSub, x, 0, scaled, 0, 0)
  # Recurrence: y[i-1] feeds fb[i] (dist=1, lat=1)
  g.nodes[fb].src1 = y
  g.nodes[fb].dist1 = 1
  addExtraDep(g, y, fb, g.nodes[y].lat, 1)
  discard addNode(g, loStoreOut, y, 0, -1, 0, 0)

# Kernel 2: Dot-product / SAXPY accumulation with distance-1 accumulator recurrence
proc buildSaxpyAccum(g: var LoopDDG, seed: int32) =
  initDDG(g)
  let a = addNode(g, loLoadA, -1, 0, -1, 0, 0)
  let b = addNode(g, loLoadB, -1, 0, -1, 0, 0)
  let alpha = addNode(g, loConst, -1, 0, -1, 0, (seed and 15) + 3)
  let p0 = addNode(g, loMul, a, 0, alpha, 0, 0)
  let p1 = addNode(g, loAdd, p0, 0, b, 0, 0)
  let acc = addNode(g, loAdd, p1, 0, -1, 0, 0)
  g.nodes[acc].src1 = acc
  g.nodes[acc].dist1 = 1
  addExtraDep(g, acc, acc, g.nodes[acc].lat, 1)
  discard addNode(g, loStoreOut, acc, 0, -1, 0, 0)

# Kernel 3: 3-point stencil with mixed ALU/MEM ops
proc buildStencil3(g: var LoopDDG, seed: int32) =
  initDDG(g)
  let l0 = addNode(g, loLoadA, -1, 0, -1, 0, 0)
  let l1 = addNode(g, loLoadA, -1, 0, -1, 0, 1)
  let l2 = addNode(g, loLoadA, -1, 0, -1, 0, 2)
  let w = addNode(g, loLoadB, -1, 0, -1, 0, 0)
  let cShift = addNode(g, loConst, -1, 0, -1, 0, 2)
  let cBias = addNode(g, loConst, -1, 0, -1, 0, (seed and 31) + 7)
  let a0 = addNode(g, loAdd, l0, 0, l2, 0, 0)
  let a1 = addNode(g, loAdd, a0, 0, l1, 0, 0)
  let m0 = addNode(g, loMul, a1, 0, w, 0, 0)
  let sh = addNode(g, loShr, m0, 0, cShift, 0, 0)
  let outv = addNode(g, loXor, sh, 0, cBias, 0, 0)
  discard addNode(g, loStoreOut, outv, 0, -1, 0, 0)

# Kernel 4: Dual-recurrence LFSR-style bitmix feedback loop
proc buildBitmixRecurrence(g: var LoopDDG, seed: int32) =
  initDDG(g)
  let inp = addNode(g, loLoadA, -1, 0, -1, 0, 0)
  let k = addNode(g, loConst, -1, 0, -1, 0, (seed and 15) + 5)
  let mix1 = addNode(g, loXor, inp, 0, -1, 0, 17)
  let mix2 = addNode(g, loAdd, mix1, 0, k, 0, 0)
  let mix3 = addNode(g, loXor, mix2, 0, -1, 0, 29)
  # Distance-1 and Distance-2 feedback edges
  g.nodes[mix1].src1 = mix3
  g.nodes[mix1].dist1 = 1
  addExtraDep(g, mix3, mix1, g.nodes[mix3].lat, 1)
  g.nodes[mix3].src1 = mix2
  g.nodes[mix3].dist1 = 2
  addExtraDep(g, mix2, mix3, g.nodes[mix2].lat, 2)
  discard addNode(g, loStoreOut, mix3, 0, -1, 0, 0)

var
  gDDG: LoopDDG
  gArrA: array[32, int32]
  gArrB: array[32, int32]
  gOutSeq: array[32, int32]
  gOutPipe: array[32, int32]

# Vectorizable 4-lane accumulator (encourages clang SIMD128 emission alongside indirect table calls)
proc simdMixDigest(buf: ptr array[32, int32], n: int32): uint64 =
  var lane0, lane1, lane2, lane3: uint32 = 0x12345678'u32
  var i: int32 = 0
  while i + 3 < n:
    lane0 = (lane0 + uint32(buf[i])) xor 0x9e3779b9'u32
    lane1 = (lane1 + uint32(buf[i + 1])) xor 0x7f4a7c15'u32
    lane2 = (lane2 + uint32(buf[i + 2])) xor 0xbf58476d'u32
    lane3 = (lane3 + uint32(buf[i + 3])) xor 0x94d049bb'u32
    i += 4
  (uint64(lane0 xor lane2) shl 32) or uint64(lane1 xor lane3)

proc benchmark*(): uint64 {.exportc.} =
  let builders: array[5, KernelBuilder] = [
    buildFir4,
    buildIirFeedback,
    buildSaxpyAccum,
    buildStencil3,
    buildBitmixRecurrence,
  ]
  var h: uint64 = 14695981039346656037'u64
  var rng: uint64 = 0x243f6a8885a308d3'u64

  for round in 0'i32 ..< 16'i32:
    for i in 0 ..< 32:
      gArrA[i] = cast[int32](splitmix64(rng) and 0xFF'u64) - 128
      gArrB[i] = cast[int32](splitmix64(rng) and 0x7F'u64) - 64

    for k in 0'i32 ..< 5'i32:
      builders[k](gDDG, round * 7 + k)
      let plan = runSwingModuloSchedule(gDDG)
      if not plan.success:
        return 0xDEAD1000'u64 or uint64(k)

      if not verifySMSSchedule(gDDG, plan, gArrA, gArrB, 24, gOutSeq, gOutPipe):
        return 0xDEAD2000'u64 or uint64(k)

      h = fnv1a64(h, uint64(plan.ii))
      h = fnv1a64(h, uint64(plan.maxStage))
      h = fnv1a64(h, uint64(plan.regPressure))
      h = fnv1a64(h, uint64(gDDG.resMII))
      h = fnv1a64(h, uint64(gDDG.recMII))
      h = fnv1a64(h, simdMixDigest(addr gOutPipe, 24))
      for u in 0 ..< gDDG.nNodes:
        h = fnv1a64(h, uint64(plan.sched[u]))
        h = fnv1a64(h, uint64(plan.order[u]))
  h
