{.push checks: off.}

import bsdf_types
import disney_bsdf

proc glorp_heap_reset() {.importc.}
proc bsdf_tonemap_pack4_simd(r4, g4, b4: ptr float32, outRgba16: ptr uint8) {.importc.}

const
  IMG_W = 96
  IMG_H = 96

var
  gHdrR: array[IMG_W * IMG_H, float32]
  gHdrG: array[IMG_W * IMG_H, float32]
  gHdrB: array[IMG_W * IMG_H, float32]
  gRgba: array[IMG_W * IMG_H * 4, uint8]

proc mix64(x_in: uint64): uint64 {.inline.} =
  var x = x_in + 0x9e3779b97f4a7c15'u64
  x = (x xor (x shr 30)) * 0xbf58476d1ce4e5b9'u64
  x = (x xor (x shr 27)) * 0x94d049bb133111eb'u64
  x xor (x shr 31)

proc buildMaterials(): array[5, DisneyMat] =
  # 0: Brushed Anisotropic Gold
  result[0] = DisneyMat(
    baseColor: v3(0.96'f32, 0.78'f32, 0.32'f32),
    metallic: 1.0'f32, roughness: 0.28'f32, anisotropic: 0.85'f32,
    specular: 0.5'f32, specularTint: 0.0'f32,
    sheen: 0.0'f32, sheenTint: 0.0'f32,
    clearcoat: 0.0'f32, clearcoatGloss: 0.0'f32, subsurface: 0.0'f32
  )
  # 1: Crimson Velvet (Charlie Sheen)
  result[1] = DisneyMat(
    baseColor: v3(0.62'f32, 0.06'f32, 0.12'f32),
    metallic: 0.0'f32, roughness: 0.55'f32, anisotropic: 0.0'f32,
    specular: 0.2'f32, specularTint: 0.2'f32,
    sheen: 1.0'f32, sheenTint: 0.65'f32,
    clearcoat: 0.0'f32, clearcoatGloss: 0.0'f32, subsurface: 0.15'f32
  )
  # 2: Clearcoat Candy-Blue Car Paint
  result[2] = DisneyMat(
    baseColor: v3(0.06'f32, 0.24'f32, 0.82'f32),
    metallic: 0.75'f32, roughness: 0.38'f32, anisotropic: 0.15'f32,
    specular: 0.65'f32, specularTint: 0.3'f32,
    sheen: 0.0'f32, sheenTint: 0.0'f32,
    clearcoat: 1.0'f32, clearcoatGloss: 0.92'f32, subsurface: 0.0'f32
  )
  # 3: Subsurface Jade / Wax
  result[3] = DisneyMat(
    baseColor: v3(0.18'f32, 0.74'f32, 0.48'f32),
    metallic: 0.0'f32, roughness: 0.32'f32, anisotropic: 0.0'f32,
    specular: 0.5'f32, specularTint: 0.0'f32,
    sheen: 0.15'f32, sheenTint: 0.5'f32,
    clearcoat: 0.35'f32, clearcoatGloss: 0.75'f32, subsurface: 0.9'f32
  )
  # 4: Satin Woven Slate Floor
  result[4] = DisneyMat(
    baseColor: v3(0.26'f32, 0.28'f32, 0.33'f32),
    metallic: 0.0'f32, roughness: 0.62'f32, anisotropic: 0.45'f32,
    specular: 0.4'f32, specularTint: 0.1'f32,
    sheen: 0.65'f32, sheenTint: 0.4'f32,
    clearcoat: 0.0'f32, clearcoatGloss: 0.0'f32, subsurface: 0.0'f32
  )

proc selfCheck(mats: array[5, DisneyMat]): uint64 =
  # Verify Helmholtz reciprocity: f(V, L)/ndotl == f(L, V)/ndotv for anisotropic + sheen + clearcoat
  let n = v3(0.0'f32, 1.0'f32, 0.0'f32)
  let t = v3(1.0'f32, 0.0'f32, 0.0'f32)
  let b = v3(0.0'f32, 0.0'f32, 1.0'f32)
  let v = norm(v3(0.35'f32, 0.80'f32, 0.48'f32))
  let l = norm(v3(-0.55'f32, 0.65'f32, 0.52'f32))
  let ndotl = dot(n, l)
  let ndotv = dot(n, v)
  for i in 0..3:
    let r1 = evalDisneyBSDF(mats[i], n, t, b, v, l)
    let r2 = evalDisneyBSDF(mats[i], n, t, b, l, v)
    let f1 = r1.radiance.x / ndotl
    let f2 = r2.radiance.x / ndotv
    if absF(f1 - f2) > 1e-4'f32:
      return 0xDEAD0001'u64 + uint64(i)
  0'u64

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()

  let mats = buildMaterials()
  let err = selfCheck(mats)
  if err != 0'u64:
    return err

  let lights = [
    LightSource(dir: norm(v3(0.55'f32, 0.72'f32, 0.42'f32)), radiance: v3(3.6'f32, 3.3'f32, 2.9'f32)),
    LightSource(dir: norm(v3(-0.68'f32, 0.45'f32, 0.58'f32)), radiance: v3(1.1'f32, 1.45'f32, 2.1'f32)),
    LightSource(dir: norm(v3(0.0'f32, 0.28'f32, -0.96'f32)), radiance: v3(1.6'f32, 1.2'f32, 0.9'f32)),
  ]

  let centers = [
    v3(-1.35'f32, 0.65'f32, -3.5'f32),
    v3( 0.00'f32, 0.65'f32, -3.5'f32),
    v3( 1.35'f32, 0.65'f32, -3.5'f32),
    v3( 0.00'f32, -0.32'f32, -2.55'f32),
  ]
  let radii = [0.56'f32, 0.56'f32, 0.56'f32, 0.46'f32]

  var totalSpec = 0.0'f32
  var totalSheen = 0.0'f32
  var totalCoat = 0.0'f32

  let camPos = v3(0.0'f32, 0.55'f32, 0.4'f32)
  for y in 0..<IMG_H:
    let ny = (1.0'f32 - 2.0'f32 * (float32(y) + 0.5'f32) / float32(IMG_H)) * 0.58'f32
    for x in 0..<IMG_W:
      let nx = (2.0'f32 * (float32(x) + 0.5'f32) / float32(IMG_W) - 1.0'f32) * 0.72'f32
      let rd = norm(v3(nx, ny - 0.08'f32, -1.0'f32))
      let v = rd * -1.0'f32

      var bestT = 1e18'f32
      var hitMat = -1
      var hitN = v3(0.0'f32, 1.0'f32, 0.0'f32)

      # Intersect 4 spheres
      for s in 0..3:
        let oc = camPos - centers[s]
        let bcoef = dot(oc, rd)
        let ccoef = dot(oc, oc) - radii[s] * radii[s]
        let disc = bcoef * bcoef - ccoef
        if disc > 0.0'f32:
          let tHit = -bcoef - sqrtF(disc)
          if tHit > 0.01'f32 and tHit < bestT:
            bestT = tHit
            hitMat = s
            let p = camPos + rd * tHit
            hitN = norm(p - centers[s])

      # Intersect floor plane y = -0.8
      if rd.y < -1e-4'f32:
        let tFloor = (-0.8'f32 - camPos.y) / rd.y
        if tFloor > 0.01'f32 and tFloor < bestT:
          bestT = tFloor
          hitMat = 4
          hitN = v3(0.0'f32, 1.0'f32, 0.0'f32)

      let pIdx = y * IMG_W + x
      if hitMat >= 0:
        let frame = makeTangentFrame(hitN)
        var col = mats[hitMat].baseColor * 0.06'f32
        for li in 0..2:
          let eval = evalDisneyBSDF(mats[hitMat], hitN, frame.t, frame.b, v, lights[li].dir)
          col = col + eval.radiance * lights[li].radiance
          totalSpec += eval.specEnergy
          totalSheen += eval.sheenEnergy
          totalCoat += eval.coatEnergy
        gHdrR[pIdx] = col.x
        gHdrG[pIdx] = col.y
        gHdrB[pIdx] = col.z
      else:
        let skyT = clampF(0.5'f32 * (rd.y + 1.0'f32), 0.0'f32, 1.0'f32)
        gHdrR[pIdx] = lerp(0.14'f32, 0.36'f32, skyT)
        gHdrG[pIdx] = lerp(0.16'f32, 0.48'f32, skyT)
        gHdrB[pIdx] = lerp(0.22'f32, 0.72'f32, skyT)

  var h = 0x4449534E45594253'u64 # "DISNEYBS"
  var i = 0
  while i + 4 <= IMG_W * IMG_H:
    bsdf_tonemap_pack4_simd(addr gHdrR[i], addr gHdrG[i], addr gHdrB[i], addr gRgba[i * 4])
    i += 4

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

  if totalSheen <= 1.0'f32 or totalCoat <= 1.0'f32 or totalSpec <= 1.0'f32:
    return 0xDEAD0010'u64
  h = mix64(h xor uint64(totalSpec * 100.0'f32))
  h = mix64(h xor uint64(totalSheen * 100.0'f32))
  h = mix64(h xor uint64(totalCoat * 100.0'f32))
  return h
