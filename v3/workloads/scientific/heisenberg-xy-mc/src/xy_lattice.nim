import std/math

const
  TwoPi* = 6.28318530717958647692
  PiVal* = 3.14159265358979323846

proc xySimdReduceObs(
  cosX, sinX, exCos, exSin: ptr float64,
  n: cint,
  outMx, outMy, outSumCos, outSumSin: ptr float64
) {.importc: "xy_simd_reduce_obs", cdecl.}

proc xyCountVorticesTail(theta: ptr float64, L: cint): uint64 {.importc: "xy_count_vortices_tail", cdecl.}

type
  XyObservable* = object
    beta*: float64
    energyPerSpin*: float64
    magPerSpin*: float64
    helicityModulus*: float64
    vortexDensity*: float64
    posVortices*: uint64
    negVortices*: uint64
    wolffAccepted*: uint64

  XyModel* = object
    L*: int
    n*: int
    theta*: seq[float64]
    cosT*: seq[float64]
    sinT*: seq[float64]
    exCos*: seq[float64]
    exSin*: seq[float64]
    visited*: seq[uint8]
    queue*: seq[int32]
    rng*: uint64

proc nextU64(rng: var uint64): uint64 {.inline.} =
  rng += 0x9E3779B97F4A7C15'u64
  var z = rng
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

proc nextF64(rng: var uint64): float64 {.inline.} =
  float64(nextU64(rng) shr 11) * (1.0 / 9007199254740992.0)

proc wrapAngle(a: float64): float64 {.inline.} =
  var x = a
  while x >= PiVal: x -= TwoPi
  while x < -PiVal: x += TwoPi
  x

proc initXyModel*(L: int, seed: uint64, hotStart: bool): XyModel =
  let n = L * L
  result.L = L
  result.n = n
  result.theta = newSeq[float64](n)
  result.cosT = newSeq[float64](n)
  result.sinT = newSeq[float64](n)
  result.exCos = newSeq[float64](n)
  result.exSin = newSeq[float64](n)
  result.visited = newSeq[uint8](n)
  result.queue = newSeq[int32](n)
  result.rng = seed
  for i in 0 ..< n:
    let a = if hotStart: (nextF64(result.rng) - 0.5) * TwoPi else: 0.05 * (nextF64(result.rng) - 0.5)
    result.theta[i] = a
    result.cosT[i] = cos(a)
    result.sinT[i] = sin(a)

proc metropolisSweep*(m: var XyModel, beta: float64, deltaMax: float64) =
  let L = m.L
  for parity in 0 .. 1:
    for y in 0 ..< L:
      let ym = if y == 0: L - 1 else: y - 1
      let yp = if y + 1 == L: 0 else: y + 1
      let rowBase = y * L
      let ymBase = ym * L
      let ypBase = yp * L
      var x = (y + parity) and 1
      while x < L:
        let idx = rowBase + x
        let xm = if x == 0: L - 1 else: x - 1
        let xp = if x + 1 == L: 0 else: x + 1

        let hx = m.cosT[rowBase + xm] + m.cosT[rowBase + xp] + m.cosT[ymBase + x] + m.cosT[ypBase + x]
        let hy = m.sinT[rowBase + xm] + m.sinT[rowBase + xp] + m.sinT[ymBase + x] + m.sinT[ypBase + x]

        let oldC = m.cosT[idx]
        let oldS = m.sinT[idx]
        let cand = wrapAngle(m.theta[idx] + (nextF64(m.rng) * 2.0 - 1.0) * deltaMax)
        let newC = cos(cand)
        let newS = sin(cand)

        let dE = -(hx * (newC - oldC) + hy * (newS - oldS))
        if dE <= 0.0 or nextF64(m.rng) < exp(-beta * dE):
          m.theta[idx] = cand
          m.cosT[idx] = newC
          m.sinT[idx] = newS
        x += 2

proc overRelaxationSweep*(m: var XyModel) =
  ## Microcanonical over-relaxation: reflects spin across local molecular field h.
  let L = m.L
  for parity in 0 .. 1:
    for y in 0 ..< L:
      let ym = if y == 0: L - 1 else: y - 1
      let yp = if y + 1 == L: 0 else: y + 1
      let rowBase = y * L
      let ymBase = ym * L
      let ypBase = yp * L
      var x = (y + parity) and 1
      while x < L:
        let idx = rowBase + x
        let xm = if x == 0: L - 1 else: x - 1
        let xp = if x + 1 == L: 0 else: x + 1

        let hx = m.cosT[rowBase + xm] + m.cosT[rowBase + xp] + m.cosT[ymBase + x] + m.cosT[ypBase + x]
        let hy = m.sinT[rowBase + xm] + m.sinT[rowBase + xp] + m.sinT[ymBase + x] + m.sinT[ypBase + x]
        let h2 = hx * hx + hy * hy
        if h2 > 1e-18:
          let invH2 = 1.0 / h2
          let dot = hx * m.cosT[idx] + hy * m.sinT[idx]
          let newC = 2.0 * dot * hx * invH2 - m.cosT[idx]
          let newS = 2.0 * dot * hy * invH2 - m.sinT[idx]
          m.cosT[idx] = newC
          m.sinT[idx] = newS
          m.theta[idx] = arctan2(newS, newC)
        x += 2

proc wolffClusterStep*(m: var XyModel, beta: float64): int =
  ## Wolff embedded 1D Ising cluster flip along random unit vector r = (rx, ry).
  let L = m.L
  let n = m.n
  for i in 0 ..< n:
    m.visited[i] = 0'u8

  let rAngle = (nextF64(m.rng) - 0.5) * TwoPi
  let rx = cos(rAngle)
  let ry = sin(rAngle)
  let seedIdx = int(nextU64(m.rng) mod uint64(n))

  var qHead = 0
  var qTail = 0
  m.visited[seedIdx] = 1'u8
  m.queue[qTail] = int32(seedIdx)
  inc qTail

  while qHead < qTail:
    let cur = int(m.queue[qHead])
    inc qHead
    let cy = cur div L
    let cx = cur - cy * L

    let projCur = rx * m.cosT[cur] + ry * m.sinT[cur]
    let newC = m.cosT[cur] - 2.0 * projCur * rx
    let newS = m.sinT[cur] - 2.0 * projCur * ry
    m.cosT[cur] = newC
    m.sinT[cur] = newS
    m.theta[cur] = arctan2(newS, newC)

    let xm = if cx == 0: L - 1 else: cx - 1
    let xp = if cx + 1 == L: 0 else: cx + 1
    let ym = if cy == 0: L - 1 else: cy - 1
    let yp = if cy + 1 == L: 0 else: cy + 1
    let nbs = [cy * L + xm, cy * L + xp, ym * L + cx, yp * L + cx]

    for nb in nbs:
      if m.visited[nb] == 0'u8:
        let projNb = rx * m.cosT[nb] + ry * m.sinT[nb]
        # Notice projCur was sign before flip, so bond aligned if projCur * projNb > 0
        let align = projCur * projNb
        if align > 0.0:
          let pAdd = 1.0 - exp(-2.0 * beta * align)
          if nextF64(m.rng) < pAdd:
            m.visited[nb] = 1'u8
            m.queue[qTail] = int32(nb)
            inc qTail
  qTail

proc measureStep(m: var XyModel): tuple[eTotal, m2, sumCosX, sumSinX: float64] =
  let L = m.L
  let n = m.n
  var eyCos = 0.0
  for y in 0 ..< L:
    let yp = if y + 1 == L: 0 else: y + 1
    let rowBase = y * L
    let ypBase = yp * L
    for x in 0 ..< L:
      let xp = if x + 1 == L: 0 else: x + 1
      let idx = rowBase + x
      let c0 = m.cosT[idx]
      let s0 = m.sinT[idx]
      let cxp = m.cosT[rowBase + xp]
      let sxp = m.sinT[rowBase + xp]
      let cyp = m.cosT[ypBase + x]
      let syp = m.sinT[ypBase + x]
      m.exCos[idx] = c0 * cxp + s0 * sxp
      m.exSin[idx] = s0 * cxp - c0 * sxp
      eyCos += c0 * cyp + s0 * syp

  var mx, my, sumCosX, sumSinX: float64
  xySimdReduceObs(
    addr m.cosT[0], addr m.sinT[0], addr m.exCos[0], addr m.exSin[0],
    cint(n), addr mx, addr my, addr sumCosX, addr sumSinX
  )
  let eTotal = -(sumCosX + eyCos)
  let m2 = mx * mx + my * my
  (eTotal, m2, sumCosX, sumSinX)

proc runBktSimulation*(L: int, beta: float64, thermSweeps, measSweeps: int, seed: uint64): tuple[obs: XyObservable, finalTheta: seq[float64]] =
  var m = initXyModel(L, seed, hotStart = true)
  let deltaMax = if beta < 0.9: 2.2 else: 1.35

  for _ in 0 ..< thermSweeps:
    metropolisSweep(m, beta, deltaMax)
    overRelaxationSweep(m)
    discard wolffClusterStep(m, beta)

  var sumE = 0.0
  var sumM = 0.0
  var sumCosX = 0.0
  var sumSinX2 = 0.0
  var sumPosV = 0'u64
  var sumNegV = 0'u64
  var wolffTotal = 0'u64

  for _ in 0 ..< measSweeps:
    metropolisSweep(m, beta, deltaMax)
    overRelaxationSweep(m)
    overRelaxationSweep(m)
    wolffTotal += uint64(wolffClusterStep(m, beta))

    let st = measureStep(m)
    sumE += st.eTotal
    sumM += sqrt(st.m2)
    sumCosX += st.sumCosX
    sumSinX2 += st.sumSinX * st.sumSinX

    let packed = xyCountVorticesTail(addr m.theta[0], cint(L))
    sumPosV += packed shr 32
    sumNegV += packed and 0xFFFF_FFFF'u64

  let nf = float64(m.n)
  let ms = float64(measSweeps)
  result.obs = XyObservable(
    beta: beta,
    energyPerSpin: sumE / (ms * nf),
    magPerSpin: sumM / (ms * nf),
    helicityModulus: (sumCosX / ms - beta * (sumSinX2 / ms)) / nf,
    vortexDensity: float64(sumPosV + sumNegV) / (ms * nf),
    posVortices: sumPosV,
    negVortices: sumNegV,
    wolffAccepted: wolffTotal,
  )
  result.finalTheta = move(m.theta)
