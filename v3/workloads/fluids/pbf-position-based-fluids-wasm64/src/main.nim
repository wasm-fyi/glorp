import pbf

proc fnv1aMix(h: uint64, val: uint64): uint64 {.inline.} =
  var x = h xor val
  x = x * 1099511628211'u64
  return x

proc benchmark*(): uint64 {.exportc.} =
  initDamBreak(sys)

  for step in 0 ..< NumSteps:
    stepPbf(sys, step)

  var hash = 14695981039346656037'u64
  var sumX = 0.0'f64
  var sumY = 0.0'f64

  for i in 0 ..< NumParticles:
    let x = sys.x[i]
    let y = sys.y[i]
    sumX += x
    sumY += y
    hash = fnv1aMix(hash, cast[uint64](x))
    hash = fnv1aMix(hash, cast[uint64](y))
    hash = fnv1aMix(hash, cast[uint64](sys.vx[i]))
    hash = fnv1aMix(hash, cast[uint64](sys.vy[i]))

  # Sanity guard: center of mass shifted right from dam collapse and stayed bounded
  let meanX = sumX / float64(NumParticles)
  let meanY = sumY / float64(NumParticles)
  if meanX <= 0.45'f64 or meanX >= 2.35'f64 or meanY <= 0.02'f64 or meanY >= 1.55'f64:
    return 0'u64

  return hash
