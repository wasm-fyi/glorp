import cpg

proc glorp_heap_reset() {.importc.}
proc c_fabs(x: float64): float64 {.importc: "fabs", header: "<math.h>".}
proc c_sqrt(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  var acc = h
  for s in 0 ..< 8:
    acc = (acc xor ((v shr (s * 8)) and 0xff'u64)) * 1099511628211'u64
  acc

proc quantize(v, scale: float64): uint64 {.inline.} =
  cast[uint64](int64(v * scale))

proc verifyKats(checksum: var uint64): uint32 =
  var osc: HopfCpg

  # KAT 1: Limit cycle radius converges to sqrt(mu) = 1.0 and Trot locks diagonal pairs in phase
  initCpg(osc, gkTrot)
  for _ in 0 ..< 500:
    stepCpgRk4(osc, 0.004)

  for i in 0 ..< 4:
    let r = c_sqrt(osc.x[i] * osc.x[i] + osc.y[i] * osc.y[i])
    if c_fabs(r - 1.0) > 0.03:
      return 1

  # FL(0) and RR(3) must be ~0 rad apart; FL(0) and FR(1) must be ~PI rad apart
  let diagDiff = c_fabs(legPhaseDiff(osc, 0, 3))
  let latDiff = c_fabs(c_fabs(legPhaseDiff(osc, 0, 1)) - PI)
  if diagDiff > 0.12 or latDiff > 0.12:
    return 2

  # KAT 2: Continuous transition from Trot -> Bound synchronizes front pair (0,1) and rear pair (2,3) in anti-phase
  setTargetGait(osc, gkBound)
  for _ in 0 ..< 900:
    stepCpgRk4(osc, 0.004)

  let frontDiff = c_fabs(legPhaseDiff(osc, 0, 1))
  let rearDiff = c_fabs(legPhaseDiff(osc, 2, 3))
  let frontRearSep = c_fabs(legPhaseDiff(osc, 0, 2))
  if frontDiff > 0.08 or rearDiff > 0.08 or frontRearSep < 2.2:
    return 3

  checksum = fnv1a64(checksum, quantize(osc.x[0], 1e6))
  checksum = fnv1a64(checksum, quantize(osc.y[2], 1e6))
  0

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()

  var checksum = 14695981039346656037'u64
  let katErr = verifyKats(checksum)
  if katErr != 0'u32:
    return 0xDEAD0000'u64 or uint64(katErr)

  var osc: HopfCpg
  initCpg(osc, gkWalk)

  let schedule = [gkWalk, gkTrot, gkPace, gkBound, gkTrot, gkWalk]
  for phaseIdx in 0 ..< len(schedule):
    setTargetGait(osc, schedule[phaseIdx])
    let stride = 0.08 + 0.025 * float64(phaseIdx mod 3)
    let lift = 0.06 + 0.015 * float64(phaseIdx mod 2)

    for step in 0 ..< 300:
      stepCpgRk4(osc, 0.004)
      if (step mod 10) == 0:
        for leg in 0 ..< 4:
          let pose = mapFootAndLegIk(osc, leg, stride, lift)
          checksum = fnv1a64(checksum, quantize(pose.px, 1e5))
          checksum = fnv1a64(checksum, quantize(pose.pz, 1e5))
          checksum = fnv1a64(checksum, quantize(pose.hipAngle, 1e5))
          checksum = fnv1a64(checksum, quantize(pose.kneeAngle, 1e5))
          checksum = fnv1a64(checksum, uint64(ord(pose.isSwing)))

  result = checksum
