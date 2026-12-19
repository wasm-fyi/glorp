import sellmeier

type
  OpticalSurface* = object
    curvature*: float64   # 1 / R (0 for flat)
    conic*: float64       # k conic constant
    a4*: float64          # 4th-order even aspheric coeff
    a6*: float64          # 6th-order even aspheric coeff
    a8*: float64          # 8th-order even aspheric coeff
    thickness*: float64   # z distance to next surface vertex
    semiAp*: float64      # clear aperture semi-diameter (mm)
    glass*: GlassId       # medium AFTER this surface

  RayState* = object
    x*, y*, z*: float64
    dx*, dy*, dz*: float64
    opl*: float64
    valid*: int32

proc optics_trace_surface_chain_tail*(
  surfs: ptr OpticalSurface,
  nSurfs: cint,
  idx: cint,
  nCurr: float64,
  lambdaUm: float64,
  ray: ptr RayState
) {.importc, cdecl.}

proc optics_aspheric_sag_batch4*(
  r2_ptr: ptr float32,
  a4: float32,
  a6: float32,
  a8: float32,
  out_ptr: ptr float32
) {.importc, cdecl.}

proc asphericSag*(s: OpticalSurface, r2: float64): float64 {.exportc, cdecl.} =
  let c = s.curvature
  var z = 0.0
  if c != 0.0:
    let disc = 1.0 - (1.0 + s.conic) * c * c * r2
    if disc <= 1e-12:
      return 1e9
    z = (c * r2) / (1.0 + sqrt(disc))
  let r4 = r2 * r2
  z + r4 * (s.a4 + r2 * (s.a6 + r2 * s.a8))

proc asphericNormal*(s: OpticalSurface, x, y: float64): (float64, float64, float64) =
  let r2 = x * x + y * y
  let c = s.curvature
  var dzdr_over_r = 0.0
  if c != 0.0:
    let disc = 1.0 - (1.0 + s.conic) * c * c * r2
    if disc <= 1e-12:
      return (0.0, 0.0, 1.0)
    dzdr_over_r = c / sqrt(disc)
  # d(a4*r^4 + a6*r^6 + a8*r^8)/dr / r = 4*a4*r^2 + 6*a6*r^4 + 8*a8*r^6
  let poly = 4.0 * s.a4 + r2 * (6.0 * s.a6 + r2 * 8.0 * s.a8)
  let slope = dzdr_over_r + r2 * poly
  let nx = -x * slope
  let ny = -y * slope
  let nz = 1.0
  let invLen = 1.0 / sqrt(nx * nx + ny * ny + nz * nz)
  (nx * invLen, ny * invLen, nz * invLen)

proc stepSingleSurfaceIdxC*(
  surfs: ptr UncheckedArray[OpticalSurface],
  idx: cint,
  nCurr: float64,
  lambdaUm: float64,
  ray: ptr RayState
): float64 {.exportc, cdecl.} =
  if ray.valid == 0:
    return nCurr
  let surf = surfs[int(idx)]
  let nNext = refractiveIndex(surf.glass, lambdaUm)

  if abs(ray.dz) < 1e-12:
    ray.valid = 0
    return nNext

  # Initial intersection with vertex tangent plane z = 0
  var t = -ray.z / ray.dz
  if t < -100.0 or t > 1e6:
    ray.valid = 0
    return nNext

  # Newton-Raphson iteration onto aspheric surface F(t) = z(t) - sag(x(t), y(t)) = 0
  for iter in 0 ..< 10:
    let px = ray.x + t * ray.dx
    let py = ray.y + t * ray.dy
    let pz = ray.z + t * ray.dz
    let r2 = px * px + py * py
    let sag = asphericSag(surf, r2)
    if sag > 1e8:
      ray.valid = 0
      return nNext
    let fval = pz - sag
    if abs(fval) < 1e-11:
      break
    let (nx, ny, nz) = asphericNormal(surf, px, py)
    let denom = ray.dx * nx + ray.dy * ny + ray.dz * nz
    if abs(denom) < 1e-12:
      ray.valid = 0
      return nNext
    t = t - (fval * nz) / denom

  let ix = ray.x + t * ray.dx
  let iy = ray.y + t * ray.dy
  let iz = ray.z + t * ray.dy * 0.0 + (ray.z + t * ray.dz) - ray.z # exact ray.z + t*ray.dz
  let r2 = ix * ix + iy * iy
  if r2 > surf.semiAp * surf.semiAp:
    ray.valid = 0
    return nNext

  ray.opl += nCurr * t

  # Exact 3D Snell refraction
  let (nx0, ny0, nz0) = asphericNormal(surf, ix, iy)
  var nx = nx0
  var ny = ny0
  var nz = nz0
  var cosI = -(ray.dx * nx + ray.dy * ny + ray.dz * nz)
  if cosI < 0.0:
    nx = -nx
    ny = -ny
    nz = -nz
    cosI = -cosI

  let eta = nCurr / nNext
  let k = 1.0 - eta * eta * (1.0 - cosI * cosI)
  if k < 0.0:
    # Total internal reflection -> terminate vignetted/TIR ray
    ray.valid = 0
    return nNext

  let factor = eta * cosI - sqrt(k)
  var ndx = eta * ray.dx + factor * nx
  var ndy = eta * ray.dy + factor * ny
  var ndz = eta * ray.dz + factor * nz
  let invD = 1.0 / sqrt(ndx * ndx + ndy * ndy + ndz * ndz)
  ndx *= invD
  ndy *= invD
  ndz *= invD

  # Shift local origin to next surface vertex (z_next = z_curr - surf.thickness)
  ray.x = ix
  ray.y = iy
  ray.z = iz - surf.thickness
  ray.dx = ndx
  ray.dy = ndy
  ray.dz = ndz
  return nNext
