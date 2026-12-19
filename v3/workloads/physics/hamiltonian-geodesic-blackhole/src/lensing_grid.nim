import kerr_metric, geodesic_rk4

type
  GridSummary* = object
    shadowPixels*: int32
    diskPixels*: int32
    escapedPixels*: int32
    secondaryRingHits*: int32
    totalFlux*: float64
    maxCarterDrift*: float64
    meanRedshift*: float64
    phiSum*: float64

proc renderLensingGrid*(
  gridSize: int32,
  spin: float64,
  thObs: float64,
  rObs: float64,
  fluxOut: ptr UncheckedArray[float64]
): GridSummary =
  let kp = initKerrParams(1.0, spin)
  let rDiskOuter = 14.0
  let rEscape = rObs + 6.0
  let fov = 14.0

  var shadowCnt: int32 = 0
  var diskCnt: int32 = 0
  var escCnt: int32 = 0
  var secHits: int32 = 0
  var maxDrift = 0.0
  var zSum = 0.0
  var phiSum = 0.0

  let n = int(gridSize)
  for iy in 0 ..< n:
    let beta = ((float64(iy) + 0.5) / float64(n) - 0.5) * 2.0 * fov
    for ix in 0 ..< n:
      let alpha = ((float64(ix) + 0.5) / float64(n) - 0.5) * 2.0 * fov
      let res = traceKerrRay(alpha, beta, rObs, thObs, kp, rDiskOuter, rEscape)
      fluxOut[iy * n + ix] = res.intensity
      if res.kind == 0:
        shadowCnt += 1
      elif res.kind == 1:
        diskCnt += 1
        zSum += res.redshift
      else:
        escCnt += 1
      if res.diskCrossings >= 2:
        secHits += 1
      if res.carterDrift > maxDrift:
        maxDrift = res.carterDrift
      phiSum += res.phiFinal

  let totalFlux = kerrTailSum(addr fluxOut[0], gridSize * gridSize)
  let meanZ = if diskCnt > 0: zSum / float64(diskCnt) else: 1.0
  result = GridSummary(
    shadowPixels: shadowCnt,
    diskPixels: diskCnt,
    escapedPixels: escCnt,
    secondaryRingHits: secHits,
    totalFlux: totalFlux,
    maxCarterDrift: maxDrift,
    meanRedshift: meanZ,
    phiSum: phiSum
  )
