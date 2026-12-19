{.push checks: off.}

import hydraulics
import moc

var gSys: PenstockSystem

proc f64Bits(x: float64): uint64 {.inline.} =
  cast[ptr uint64](unsafeAddr x)[]

proc fnv1a64U64(h: uint64; v: uint64): uint64 {.inline.} =
  var acc = h
  for s in 0 ..< 8:
    acc = acc xor ((v shr (s * 8)) and 0xff'u64)
    acc *= 1099511628211'u64
  acc

proc isFiniteF64(x: float64): bool {.inline.} =
  let bits = f64Bits(x)
  (bits and 0x7ff0_0000_0000_0000'u64) != 0x7ff0_0000_0000_0000'u64

proc verifyJoukowsky(): bool =
  # Exact frictionless single-pipe instantaneous valve closure check:
  # dH = a * V0 / g
  gSys.numReaches = 1
  gSys.reaches[0] = initReach(1200.0, 1.0, 1200.0, 0.0, 100.0, 100.0, 0.0, 24)
  gSys.hRes = 150.0
  gSys.kEntrance = 0.0
  gSys.enableCavitation = false
  gSys.tank.enabled = false
  gSys.valve = ValveSchedule(h0Loss: 50.0, q0: 2.0, hDown: 100.0, tClose1: 0.0, tauKnee: 0.0, tTotal: 0.0)

  initSteadyState(gSys, 2.0, true)
  var cavEv = 0'u32
  var maxCav = 0.0
  stepMoc(gSys, gSys.dt, true, cavEv, maxCav)

  let hValve = gSys.hCurr[0][24]
  let dHSim = hValve - 150.0
  let v0 = 2.0 / gSys.reaches[0].area
  let dHJoukowsky = (gSys.reaches[0].waveSpeed * v0) / Gravity
  let relErr = absF64(dHSim - dHJoukowsky) / dHJoukowsky
  relErr < 1e-9

proc runScenario(steps: int; frictionless: bool; checksum: var uint64): TransientMetrics =
  var met: TransientMetrics
  met.maxHead = gSys.hCurr[0][0]
  met.minHead = gSys.hCurr[0][0]
  var t = 0.0

  for step in 0 ..< steps:
    t += gSys.dt
    stepMoc(gSys, t, frictionless, met.totalCavEvents, met.maxCavVolume)

    for k in 0 ..< gSys.numReaches:
      let n = gSys.reaches[k].nSeg
      for i in 0 .. n:
        let h = gSys.hCurr[k][i]
        if not isFiniteF64(h):
          met.maxHead = -1e30
          return met
        if h > met.maxHead: met.maxHead = h
        if h < met.minHead: met.minHead = h

    if (step and 15) == 15:
      let kLast = gSys.numReaches - 1
      let nLast = gSys.reaches[kLast].nSeg
      checksum = fnv1a64U64(checksum, f64Bits(gSys.hCurr[kLast][nLast]))
      checksum = fnv1a64U64(checksum, f64Bits(gSys.qCurr[0][0]))

  let kLast = gSys.numReaches - 1
  let nLast = gSys.reaches[kLast].nSeg
  met.maxSpikeOverStatic = met.maxHead - gSys.hRes
  met.finalFlow = gSys.qCurr[kLast][nLast]
  checksum = fnv1a64U64(checksum, f64Bits(met.maxHead))
  checksum = fnv1a64U64(checksum, f64Bits(met.minHead))
  checksum = fnv1a64U64(checksum, uint64(met.totalCavEvents))
  checksum = fnv1a64U64(checksum, f64Bits(met.maxCavVolume))
  met

proc setupCompoundPenstock(withTank: bool; tClose1, tauKnee, tTotal: float64;
                           q0: float64; enableCav: bool) =
  gSys.numReaches = 3
  # Reach 0: Upper tunnel (1200m, D=2.4m, a=1000 m/s, 24 seg -> dx=50, dt=0.05s)
  gSys.reaches[0] = initReach(1200.0, 2.4, 1000.0, 0.00015, 220.0, 180.0, 0.015, 24)
  # Reach 1: Mid inclined shaft (900m, D=1.8m, a=1125 m/s, 16 seg -> dx=56.25, dt=0.05s)
  gSys.reaches[1] = initReach(900.0, 1.8, 1125.0, 0.00008, 180.0, 75.0, 0.020, 16)
  # Reach 2: Lower steel penstock (720m, D=1.4m, a=1200 m/s, 12 seg -> dx=60, dt=0.05s)
  gSys.reaches[2] = initReach(720.0, 1.4, 1200.0, 0.000045, 75.0, 0.0, 0.025, 12)

  gSys.hRes = 250.0
  gSys.kEntrance = 0.5
  gSys.enableCavitation = enableCav
  gSys.tank = SurgeTank(
    enabled: withTank,
    reachAfter: 1,
    area: 38.0,
    orificeCdA: 1.85,
    level: 0.0,
    qTank: 0.0
  )
  gSys.valve = ValveSchedule(
    h0Loss: 0.0,
    q0: q0,
    hDown: 12.0,
    tClose1: tClose1,
    tauKnee: tauKnee,
    tTotal: tTotal
  )
  initSteadyState(gSys, q0, false)

proc benchmark*(): uint64 {.exportc.} =
  if not verifyJoukowsky():
    return 0xDEAD0001'u64

  var checksum = 14695981039346656037'u64

  # Scenario 1: Rapid valve closure without surge tank (severe overpressure)
  setupCompoundPenstock(false, 1.0, 0.25, 2.2, 11.5, false)
  let m1 = runScenario(220, false, checksum)
  if m1.maxHead <= gSys.hRes:
    return 0xDEAD0002'u64

  # Scenario 2: Same closure WITH throttled surge tank (must attenuate peak head)
  setupCompoundPenstock(true, 1.0, 0.25, 2.2, 11.5, false)
  let m2 = runScenario(220, false, checksum)
  if m2.maxHead >= m1.maxHead:
    return 0xDEAD0003'u64
  checksum = fnv1a64U64(checksum, f64Bits(gSys.tank.level))

  # Scenario 3: Two-stage governor closure on long penstock
  setupCompoundPenstock(true, 1.2, 0.18, 5.2, 13.0, false)
  let m3 = runScenario(260, false, checksum)
  if m3.maxHead < gSys.hRes:
    return 0xDEAD0004'u64

  # Scenario 4: Slamming closure with vaporous cavitation (DVCM column separation)
  setupCompoundPenstock(false, 0.35, 0.10, 0.70, 14.5, true)
  let m4 = runScenario(200, false, checksum)
  if m4.totalCavEvents == 0'u32 or m4.maxHead <= gSys.hRes:
    return 0xDEAD0005'u64

  checksum
