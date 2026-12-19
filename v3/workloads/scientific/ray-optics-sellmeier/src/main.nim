import sellmeier, aspheric, lens_systems

proc glorp_heap_reset*() {.importc, cdecl.}
proc XXH64*(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}
proc optics_hinted_spot_rms_q*(dx_ptr, dy_ptr, valid_ptr: uint32, n: cint): int64 {.importc, cdecl.}

const
  PI64 = 3.14159265358979323846
  MAX_RAYS = 256

var
  g_spot_dx: array[MAX_RAYS, float64]
  g_spot_dy: array[MAX_RAYS, float64]
  g_spot_valid: array[MAX_RAYS, int32]
  g_batch_r2: array[4, float32]
  g_batch_sag: array[4, float32]

proc mix64(h, v: uint64): uint64 =
  (h xor v) * 1099511628211'u64

proc quantF64(x, scale: float64): uint64 =
  let v = x * scale
  let q = if v >= 0.0: int64(v + 0.5) else: int64(v - 0.5)
  cast[uint64](q)

proc traceFieldBundle(lens: var LensPrescription, fieldDeg: float64, lambdaIdx: int, hIn: uint64): uint64 =
  let lambdaUm = SpectralLinesUm[lambdaIdx]
  let nAir = refractiveIndex(gidAir, lambdaUm)
  let theta = fieldDeg * (PI64 / 180.0)
  let dy0 = sin(theta)
  let dz0 = cos(theta)
  let halfAp = lens.epd * 0.5

  # Trace chief ray first to establish image-plane reference center
  var chief = RayState(x: 0.0, y: 0.0, z: 0.0, dx: 0.0, dy: dy0, dz: dz0, opl: 0.0, valid: 1)
  optics_trace_surface_chain_tail(addr lens.surfs[0], lens.numSurfs, 0, nAir, lambdaUm, addr chief)
  if chief.valid == 0:
    return 0xDEAD0001'u64

  # Hexapolar pupil rings: 4 radial rings x 12 azimuths + center ray = 49 rays
  var rayCount = 0
  g_spot_dx[0] = 0.0
  g_spot_dy[0] = 0.0
  g_spot_valid[0] = 1
  rayCount = 1

  let rings = 4
  let spokes = 12
  for ring in 1 .. rings:
    let rho = (float64(ring) / float64(rings)) * halfAp * 0.92
    for sp in 0 ..< spokes:
      let phi = (2.0 * PI64 * float64(sp)) / float64(spokes)
      let px = rho * cos(phi)
      let py = rho * sin(phi)
      var r = RayState(x: px, y: py, z: 0.0, dx: 0.0, dy: dy0, dz: dz0, opl: 0.0, valid: 1)
      optics_trace_surface_chain_tail(addr lens.surfs[0], lens.numSurfs, 0, nAir, lambdaUm, addr r)
      if r.valid != 0:
        g_spot_dx[rayCount] = r.x - chief.x
        g_spot_dy[rayCount] = r.y - chief.y
        g_spot_valid[rayCount] = 1
      else:
        g_spot_dx[rayCount] = 0.0
        g_spot_dy[rayCount] = 0.0
        g_spot_valid[rayCount] = 0
      rayCount += 1

  # Use relaxed-simd 4-wide aspheric sag batch kernel on pupil radii
  for b in 0 ..< 4:
    let r = (float32(b + 1) * 0.22'f32) * float32(halfAp)
    g_batch_r2[b] = r * r
  optics_aspheric_sag_batch4(
    addr g_batch_r2[0],
    float32(lens.surfs[0].a4),
    float32(lens.surfs[0].a6),
    float32(lens.surfs[0].a8),
    addr g_batch_sag[0]
  )

  let rmsQ = optics_hinted_spot_rms_q(
    cast[uint32](addr g_spot_dx[0]),
    cast[uint32](addr g_spot_dy[0]),
    cast[uint32](addr g_spot_valid[0]),
    cint(rayCount)
  )

  var h = mix64(hIn, cast[uint64](rmsQ))
  h = mix64(h, quantF64(chief.y, 100000.0))
  h = mix64(h, quantF64(chief.opl, 10000.0))
  h = mix64(h, quantF64(float64(g_batch_sag[3]), 1000000.0))
  # Quantize ray spot coordinates before XXH64 so FMA/rounding is bit-exact
  var qBuf: array[MAX_RAYS * 2, int32]
  for i in 0 ..< rayCount:
    qBuf[i * 2] = int32(g_spot_dx[i] * 100000.0)
    qBuf[i * 2 + 1] = int32(g_spot_dy[i] * 100000.0)
  h = mix64(h, XXH64(addr qBuf[0], csize_t(rayCount * 2 * sizeof(int32)), uint64(lens.nameId * 100 + lambdaIdx)))
  h

proc benchmark*(): uint64 {.exportc: "benchmark", cdecl.} =
  glorp_heap_reset()
  var h = 14695981039346656037'u64

  var lenses = [buildDoubleGauss(), buildApoTriplet(), buildAsphericWide()]
  let fields = [0.0, 5.0, 10.0, 15.0]

  for li in 0 ..< 3:
    # Measure longitudinal chromatic aberration (F-line vs C-line BFL)
    let bflF = paraxialBackFocal(lenses[li], SpectralLinesUm[1])
    let bflD = paraxialBackFocal(lenses[li], SpectralLinesUm[2])
    let bflC = paraxialBackFocal(lenses[li], SpectralLinesUm[3])
    h = mix64(h, quantF64(bflD, 10000.0))
    h = mix64(h, quantF64(bflF - bflC, 100000.0))

    for fi in 0 ..< 4:
      # Reduce field angle for long-focus Apo Triplet (narrower FOV)
      let fdeg = if li == 1: fields[fi] * 0.25 else: fields[fi]
      for wi in 0 ..< 5:
        h = traceFieldBundle(lenses[li], fdeg, wi, h)
        if h == 0xDEAD0001'u64:
          return h

  return h
