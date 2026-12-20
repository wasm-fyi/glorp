{.push checks: off.}

import vec3
import stumpff
import lambert

const
  MU_EARTH = 398600.4418'f64       # km^3 / s^2
  MU_SUN   = 132712440018.0'f64    # km^3 / s^2
  AU_KM    = 149597870.7'f64
  DAY_SEC  = 86400.0'f64

proc mix64(hIn, x: uint64): uint64 {.inline.} =
  var h = hIn xor x
  h *= 0x100000001b3'u64
  h = h xor (h shr 33)
  h *= 0xff51afd7ed558ccd'u64
  h xor (h shr 33)

proc quantize(v: float64; scale: float64): uint64 {.inline.} =
  let s = v * scale
  var clamped = s
  if clamped > 9.0e15: clamped = 9.0e15
  elif clamped < -9.0e15: clamped = -9.0e15
  let rounded = if clamped >= 0.0: clamped + 0.5 else: clamped - 0.5
  cast[uint64](int64(rounded))

proc verifyStumpffAndLambert(): bool =
  # 1. Verify Stumpff C(0)=1/2, S(0)=1/6 and continuity across z = +-1e-6
  let (c0, s0) = stumpffCS(0.0)
  if c_fabs(c0 - 0.5) > 1.0e-14 or c_fabs(s0 - (1.0 / 6.0)) > 1.0e-14:
    return false
  let (cp, sp) = stumpffCS(2.0e-6)
  let (cm, sm) = stumpffCS(-2.0e-6)
  if c_fabs(cp - c0) > 1.0e-6 or c_fabs(cm - c0) > 1.0e-6:
    return false
  if c_fabs(sp - s0) > 1.0e-6 or c_fabs(sm - s0) > 1.0e-6:
    return false

  # 2. Classic Vallado Example 7-5 test case (r1 = [15945.34, 0, 0], r2 = [12214.83899, 10249.46731, 0], dt = 76*60 s)
  let r1 = vec3(15945.34, 0.0, 0.0)
  let r2 = vec3(12214.83899, 10249.46731, 0.0)
  let dt = 76.0 * 60.0
  let sol = solveLambert(r1, r2, dt, MU_EARTH, true)
  if not sol.converged:
    return false
  let prop = propagateKeplerUniversal(r1, sol.v1, dt, MU_EARTH)
  let rErr = norm(prop.r - r2) / norm(r2)
  let vErr = norm(prop.v - sol.v2) / norm(sol.v2)
  if rErr > 1.0e-7 or vErr > 1.0e-7:
    return false

  # 3. Hyperbolic Earth-escape transfer check
  let r1h = vec3(7000.0, 0.0, 0.0)
  let r2h = vec3(-18000.0, 32000.0, 4500.0)
  let dtH = 4200.0
  let solH = solveLambert(r1h, r2h, dtH, MU_EARTH, true)
  if not solH.converged or solH.e <= 1.0:
    return false
  let propH = propagateKeplerUniversal(r1h, solH.v1, dtH, MU_EARTH)
  if norm(propH.r - r2h) / norm(r2h) > 1.0e-7:
    return false

  true

proc benchmark*(): uint64 {.exportc.} =
  if not verifyStumpffAndLambert():
    return 0xDEAD000100000001'u64

  var checksum = 0xcbf29ce484222325'u64

  # Suite 1: Earth-centered transfers (LEO->GEO, GTO->GEO plane change, Molniya, retrograde, bi-elliptic legs)
  for k in 0 ..< 48:
    let kf = float64(k)
    let depEl = OrbitalElements(
      a: 6778.0 + 180.0 * float64(k and 7),
      e: 0.002 + 0.015 * float64(k mod 5),
      inc: 0.12 + 0.04 * float64(k mod 6),
      raan: 0.25 * kf,
      argp: 0.18 * kf,
      nu: 0.31 * kf
    )
    let arrEl = OrbitalElements(
      a: 26560.0 + 2200.0 * float64(k mod 8),
      e: 0.01 + 0.08 * float64(k mod 4),
      inc: 0.02 + 0.06 * float64((k + 2) mod 7),
      raan: 0.25 * kf + 0.15,
      argp: 0.42 * kf,
      nu: 0.31 * kf + 1.15 + 0.07 * float64(k mod 9)
    )
    let s1 = elementsToState(depEl, MU_EARTH)
    let s2 = elementsToState(arrEl, MU_EARTH)
    let rMean = 0.5 * (norm(s1.r) + norm(s2.r))
    # Nominal Hohmann-like half period scaled across fast/slow transfers
    let tHohmann = PI * c_sqrt((rMean * rMean * rMean) / MU_EARTH)
    let dt = tHohmann * (0.55 + 0.09 * float64(k mod 11))
    let prograde = (k and 3) != 3

    let sol = solveLambert(s1.r, s2.r, dt, MU_EARTH, prograde)
    if not sol.converged:
      return 0xDEAD000100000002'u64 or uint64(k)

    # Check boundary condition via universal Kepler propagation every 4th case
    if (k and 3) == 0:
      let prop = propagateKeplerUniversal(s1.r, sol.v1, dt, MU_EARTH)
      if norm(prop.r - s2.r) / norm(s2.r) > 1.0e-6:
        return 0xDEAD000100000003'u64 or uint64(k)

    let dv1 = norm(sol.v1 - s1.v)
    let dv2 = norm(s2.v - sol.v2)
    checksum = mix64(checksum, quantize(dv1 + dv2, 1.0e5))
    checksum = mix64(checksum, quantize(sol.e, 1.0e7))
    checksum = mix64(checksum, quantize(sol.z, 1.0e6))

  # Suite 2: Heliocentric interplanetary porkchop sweep (Earth -> Mars / Venus / Jupiter)
  let planets = [
    (a: 1.0 * AU_KM, e: 0.0167, inc: 0.0001, periodDays: 365.25),
    (a: 1.52368 * AU_KM, e: 0.0934, inc: 0.0323, periodDays: 686.98),
    (a: 0.72333 * AU_KM, e: 0.0067, inc: 0.0592, periodDays: 224.70),
    (a: 5.20336 * AU_KM, e: 0.0489, inc: 0.0228, periodDays: 4332.59)
  ]

  for leg in 0 ..< 3:
    let depBody = planets[0]
    let arrBody = planets[leg + 1]
    for win in 0 ..< 24:
      let tDepDays = 22.0 * float64(win)
      let tofDays = (if leg == 0: 165.0 elif leg == 1: 115.0 else: 620.0) + 14.0 * float64(win mod 10)
      let nuDep = TWO_PI * (tDepDays / depBody.periodDays)
      let nuArr = TWO_PI * ((tDepDays + tofDays) / arrBody.periodDays) + 0.45

      let el1 = OrbitalElements(a: depBody.a, e: depBody.e, inc: depBody.inc, raan: 0.0, argp: 1.79, nu: nuDep)
      let el2 = OrbitalElements(a: arrBody.a, e: arrBody.e, inc: arrBody.inc, raan: 0.86, argp: 5.00, nu: nuArr)
      let st1 = elementsToState(el1, MU_SUN)
      let st2 = elementsToState(el2, MU_SUN)

      let dtSec = tofDays * DAY_SEC
      let sol = solveLambert(st1.r, st2.r, dtSec, MU_SUN, true)
      if not sol.converged:
        return 0xDEAD000100000004'u64 or uint64(leg * 32 + win)

      let vInfDep = norm(sol.v1 - st1.v)
      let vInfArr = norm(st2.v - sol.v2)
      checksum = mix64(checksum, quantize(vInfDep, 1.0e4))
      checksum = mix64(checksum, quantize(vInfArr, 1.0e4))
      checksum = mix64(checksum, quantize(sol.z, 1.0e6))

  checksum

{.pop.}
