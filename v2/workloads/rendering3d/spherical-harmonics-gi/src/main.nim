{.push checks: off.}

import sh_math
import probe_grid

proc glorp_heap_reset() {.importc.}
proc sh_eval_irradiance_simd(r12, g12, b12, y12, outRgb: ptr float32) {.importc.}
proc sh_tonemap_pack4_simd(r4, g4, b4: ptr float32, outRgba16: ptr uint8) {.importc.}

const
  IMG_W = 96
  IMG_H = 64

var
  gProbes: array[NUM_PROBES, ShProbe]
  gHdrR: array[IMG_W * IMG_H, float32]
  gHdrG: array[IMG_W * IMG_H, float32]
  gHdrB: array[IMG_W * IMG_H, float32]
  gRgba: array[IMG_W * IMG_H * 4, uint8]

proc mix64(x_in: uint64): uint64 {.inline.} =
  var x = x_in + 0x9e3779b97f4a7c15'u64
  x = (x xor (x shr 30)) * 0xbf58476d1ce4e5b9'u64
  x = (x xor (x shr 27)) * 0x94d049bb133111eb'u64
  x xor (x shr 31)

proc verifySHInvariants(): uint64 =
  # 1. Orthonormality of Y_0..Y_8 over unit sphere (64 Fibonacci directions)
  var y: array[12, float32]
  var gram00 = 0.0'f32
  var gram03 = 0.0'f32
  let w = (4.0'f32 * PI) / 128.0'f32
  for i in 0..<128:
    let d = fibonacciSphereDir(i, 128)
    evalSHBasis9(d, y)
    gram00 += y[0] * y[0] * w
    gram03 += y[0] * y[3] * w
  if absF(gram00 - 1.0'f32) > 0.03'f32:
    return 0xDEAD0001'u64
  if absF(gram03) > 0.03'f32:
    return 0xDEAD0002'u64

  # 2. Constant unit radiance L(w)=1 -> Ramamoorthi-Hanrahan irradiance E(n) == PI
  var unitProbe: ShProbe
  for k in 0..<12:
    unitProbe.r[k] = 0.0'f32
    unitProbe.g[k] = 0.0'f32
    unitProbe.b[k] = 0.0'f32
  unitProbe.r[0] = (1.0'f32 / SH_C0) * A0_COS
  unitProbe.g[0] = unitProbe.r[0]
  unitProbe.b[0] = unitProbe.r[0]
  evalSHBasis9(norm(v3(0.3'f32, 0.8'f32, -0.5'f32)), y)
  var rgb: array[4, float32]
  sh_eval_irradiance_simd(addr unitProbe.r[0], addr unitProbe.g[0], addr unitProbe.b[0], addr y[0], addr rgb[0])
  if absF(rgb[0] - PI) > 1e-4'f32:
    return 0xDEAD0003'u64
  0'u64

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()

  let err = verifySHInvariants()
  if err != 0'u64:
    return err

  # 1. Bake 6x4x6 = 144 Order-3 SH irradiance probes
  bakeProbeGrid(gProbes)

  # 2. Render 96x64 Cornell-style scene combining direct lighting + trilinear SH probe GI
  let camPos = v3(0.0'f32, 1.45'f32, 2.75'f32)
  var giAccum = 0.0'f32

  for y in 0..<IMG_H:
    let ny = (1.0'f32 - 2.0'f32 * (float32(y) + 0.5'f32) / float32(IMG_H)) * 0.52'f32
    for x in 0..<IMG_W:
      let nx = (2.0'f32 * (float32(x) + 0.5'f32) / float32(IMG_W) - 1.0'f32) * 0.78'f32
      let rd = norm(v3(nx, ny - 0.06'f32, -1.0'f32))
      let hit = traceScene(camPos, rd)
      let pIdx = y * IMG_W + x
      if hit.hit:
        let direct = evalDirectLight(hit.pos, hit.nrm)
        let giIrrad = sampleTrilinearGI(gProbes, hit.pos, hit.nrm)
        let col = hit.emissive + hit.albedo * ((direct + giIrrad) * INV_PI)
        gHdrR[pIdx] = col.x
        gHdrG[pIdx] = col.y
        gHdrB[pIdx] = col.z
        giAccum += giIrrad.x + giIrrad.y + giIrrad.z
      else:
        gHdrR[pIdx] = 0.0'f32
        gHdrG[pIdx] = 0.0'f32
        gHdrB[pIdx] = 0.0'f32

  if giAccum <= 100.0'f32:
    return 0xDEAD0010'u64

  var i = 0
  while i + 4 <= IMG_W * IMG_H:
    sh_tonemap_pack4_simd(addr gHdrR[i], addr gHdrG[i], addr gHdrB[i], addr gRgba[i * 4])
    i += 4

  var h = 0x534839434F454647'u64 # "SH9COEFG"
  var p = 0
  while p + 8 <= IMG_W * IMG_H * 4:
    let word = uint64(gRgba[p + 0]) or
               (uint64(gRgba[p + 1]) shl 8) or
               (uint64(gRgba[p + 2]) shl 16) or
               (uint64(gRgba[p + 3]) shl 24) or
               (uint64(gRgba[p + 4]) shl 32) or
               (uint64(gRgba[p + 5]) shl 40) or
               (uint64(gRgba[p + 6]) shl 48) or
               (uint64(gRgba[p + 7]) shl 56)
    h = mix64(h xor word)
    p += 8

  # Also fold DC L0 probe coefficients directly
  for pr in 0..<NUM_PROBES:
    h = mix64(h xor uint64(int32(clampF(gProbes[pr].r[0] * 1024.0'f32, -1e6'f32, 1e6'f32))))
    h = mix64(h xor uint64(int32(clampF(gProbes[pr].g[0] * 1024.0'f32, -1e6'f32, 1e6'f32))))
    h = mix64(h xor uint64(int32(clampF(gProbes[pr].b[0] * 1024.0'f32, -1e6'f32, 1e6'f32))))

  h = mix64(h xor uint64(giAccum * 100.0'f32))
  return h
