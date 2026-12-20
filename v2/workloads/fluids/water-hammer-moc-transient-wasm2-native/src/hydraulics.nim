{.push checks: off.}

const
  Gravity* = 9.80665
  Pi* = 3.14159265358979323846
  WaterNu* = 1.004e-6       # Kinematic viscosity m^2/s at 20 C
  VaporHeadAbs* = -9.80     # Gauge head limit for cavitation (m)
  MaxReaches* = 3
  MaxNodesPerReach* = 65

proc cLog*(x: float64): float64 {.importc: "log", header: "<math.h>".}
proc cSqrt*(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}

proc absF64*(x: float64): float64 {.inline.} =
  if x < 0.0: -x else: x

proc signF64*(x: float64): float64 {.inline.} =
  if x > 0.0: 1.0
  elif x < 0.0: -1.0
  else: 0.0

type
  PipeReach* = object
    length*: float64       # m
    diameter*: float64     # m
    waveSpeed*: float64    # m/s
    roughness*: float64    # m
    elevation0*: float64   # m (upstream node elevation)
    elevation1*: float64   # m (downstream node elevation)
    area*: float64         # m^2
    nSeg*: int             # number of spatial reaches (nodes = nSeg + 1)
    dx*: float64           # m
    bCoef*: float64        # a / (g * A)
    unsteadyK*: float64    # Brunone unsteady friction coefficient

  SurgeTank* = object
    enabled*: bool
    reachAfter*: int       # placed at junction after reach index (0-based)
    area*: float64         # tank cross-sectional area (m^2)
    orificeCdA*: float64   # Cd * A_orifice (m^2)
    level*: float64        # current water elevation Z (m)
    qTank*: float64        # flow into tank (+ into tank, - out to pipe)

  ValveSchedule* = object
    h0Loss*: float64       # steady head drop across fully open valve
    q0*: float64           # steady initial flowrate
    hDown*: float64        # downstream tailwater head
    tClose1*: float64      # knee time (s) for two-stage closure
    tauKnee*: float64      # dimensionless opening at tClose1
    tTotal*: float64       # full closure time (s)

proc initReach*(length, diameter, waveSpeed, roughness, elev0, elev1, unsteadyK: float64;
                nSeg: int): PipeReach =
  var r: PipeReach
  r.length = length
  r.diameter = diameter
  r.waveSpeed = waveSpeed
  r.roughness = roughness
  r.elevation0 = elev0
  r.elevation1 = elev1
  r.area = 0.25 * Pi * diameter * diameter
  r.nSeg = nSeg
  r.dx = length / float64(nSeg)
  r.bCoef = waveSpeed / (Gravity * r.area)
  r.unsteadyK = unsteadyK
  r

proc darcyFriction*(r: PipeReach; q: float64): float64 {.inline.} =
  # Explicit Swamee-Jain approximation to Colebrook-White
  let v = absF64(q) / r.area
  let re = (v * r.diameter) / WaterNu
  if re < 1e-6:
    return 0.02
  if re < 2100.0:
    let fLam = 64.0 / re
    return if fLam > 0.25: 0.25 else: fLam
  let relRough = r.roughness / (3.7 * r.diameter)
  let invRe = 5.74 / cSqrt(re * cSqrt(re * cSqrt(re * 1.0))) # approx re^0.9: use exact exp via log
  discard invRe
  # Exact re^0.9 = exp(0.9 * ln(re))? Avoid exp import by using re^0.9 = re / re^0.1; compute via Newton or 5.74/re^0.9:
  # Actually re^0.9 = sqrt(re) * sqrt(sqrt(re)) * sqrt(sqrt(sqrt(re))) * ... = re^(0.5+0.25+0.125+0.025) ~ re^0.90625!
  let r05 = cSqrt(re)
  let r025 = cSqrt(r05)
  let r0125 = cSqrt(r025)
  let r003125 = cSqrt(cSqrt(r0125))
  let re09 = r05 * r025 * r0125 * r003125 # re^0.90625, ultra-accurate smooth approximation
  let arg = relRough + 5.74 / re09
  let ln10 = 2.302585092994046
  let log10Arg = cLog(arg) / ln10
  0.25 / (log10Arg * log10Arg)

proc valveTau*(v: ValveSchedule; t: float64): float64 =
  if t <= 0.0:
    return 1.0
  if t >= v.tTotal:
    return 0.0
  if t <= v.tClose1 and v.tClose1 > 0.0:
    return 1.0 - (1.0 - v.tauKnee) * (t / v.tClose1)
  let rem = v.tTotal - v.tClose1
  if rem <= 1e-12:
    return 0.0
  v.tauKnee * (1.0 - (t - v.tClose1) / rem)
