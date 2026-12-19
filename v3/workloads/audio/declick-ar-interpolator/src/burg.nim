import ar_types

proc ar_burg_accum_rsimd(ef, ebPrev: ptr float32, count: int32,
                         outNum, outDen: ptr float32) {.importc, cdecl.}
proc ar_burg_update_rsimd(efIn, ebPrev: ptr float32, count: int32,
                          km: float32, efOut, ebOut: ptr float32) {.importc, cdecl.}

var
  gEfA: array[FRAME_LEN, float32]
  gEfB: array[FRAME_LEN, float32]
  gEbA: array[FRAME_LEN, float32]
  gEbB: array[FRAME_LEN, float32]
  gPrevA: array[AR_ORDER + 1, float32]

proc estimateBurgAR*(frame: openArray[float32], n: int32, order: int32,
                     aOut: var openArray[float32]): float32 =
  ## Estimates AR(order) parameters aOut[0..order] (with aOut[0]=1.0)
  ## using Burg's forward-backward reflection-coefficient method.
  ## Returns estimated prediction error variance.
  for i in 0 ..< int(n):
    gEfA[i] = frame[i]
    gEbA[i] = frame[i]

  var energy: float32 = 0.0'f32
  for i in 0 ..< int(n):
    let v = frame[i]
    energy += v * v
  var errVar = energy / float32(n)
  if errVar < 1e-10'f32:
    errVar = 1e-10'f32

  for k in 0 .. int(order):
    aOut[k] = 0.0'f32
    gPrevA[k] = 0.0'f32
  aOut[0] = 1.0'f32
  gPrevA[0] = 1.0'f32

  var useA = true
  for m in 1 .. int(order):
    let count = n - int32(m)
    var num: float32 = 0.0'f32
    var den: float32 = 0.0'f32
    if useA:
      ar_burg_accum_rsimd(addr gEfA[m], addr gEbA[m - 1], count, addr num, addr den)
    else:
      ar_burg_accum_rsimd(addr gEfB[m], addr gEbB[m - 1], count, addr num, addr den)

    if den < 1e-12'f32:
      break

    var km = (-2.0'f32 * num) / den
    if km > 0.995'f32:
      km = 0.995'f32
    elif km < -0.995'f32:
      km = -0.995'f32

    for k in 0 ..< m:
      gPrevA[k] = aOut[k]
    aOut[m] = km
    for k in 1 ..< m:
      aOut[k] = gPrevA[k] + km * gPrevA[m - k]

    errVar = errVar * (1.0'f32 - km * km)
    if errVar < 1e-12'f32:
      errVar = 1e-12'f32

    if useA:
      ar_burg_update_rsimd(addr gEfA[m], addr gEbA[m - 1], count, km,
                           addr gEfB[m], addr gEbB[m])
    else:
      ar_burg_update_rsimd(addr gEfB[m], addr gEbB[m - 1], count, km,
                           addr gEfA[m], addr gEbA[m])
    useA = not useA

  errVar
