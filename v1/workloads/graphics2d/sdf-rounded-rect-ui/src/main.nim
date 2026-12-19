{.push checks: off.}

import sdf_ui

proc glorp_heap_reset() {.importc: "glorp_heap_reset", header: "glorp_shim.h".}

const
  FbW = 160
  FbH = 120

proc fnv1aU64(hIn: uint64, v: uint64): uint64 {.inline.} =
  var h = hIn
  for s in 0 ..< 8:
    h = (h xor ((v shr uint64(s * 8)) and 0xff'u64)) * 1099511628211'u64
  h

proc packRgba(r, g, b, a: uint32): uint32 {.inline.} =
  r or (g shl 8) or (b shl 16) or (a shl 24)

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()

  # Verify analytical SDF & Gaussian shadow invariants
  let symBox = Vec4(tr: 8.0'f32, br: 8.0'f32, bl: 8.0'f32, tl: 8.0'f32)
  let dCenter = sdRoundedBox(0.0'f32, 0.0'f32, 30.0'f32, 20.0'f32, symBox)
  if dCenter >= -19.5'f32 or dCenter <= -20.5'f32:
    return 0xDEAD0001'u64
  let dEdge = sdRoundedBox(30.0'f32, 0.0'f32, 30.0'f32, 20.0'f32, symBox)
  if dEdge > 0.001'f32 or dEdge < -0.001'f32:
    return 0xDEAD0002'u64

  let shCenter = gaussianRoundedBoxShadow(0.0'f32, 0.0'f32, 30.0'f32, 20.0'f32, symBox, 6.0'f32)
  let shEdge = gaussianRoundedBoxShadow(30.0'f32, 0.0'f32, 30.0'f32, 20.0'f32, symBox, 6.0'f32)
  let shFar = gaussianRoundedBoxShadow(55.0'f32, 0.0'f32, 30.0'f32, 20.0'f32, symBox, 6.0'f32)
  if not (shCenter > shEdge and shEdge > shFar and shFar < 0.01'f32):
    return 0xDEAD0003'u64

  var fb = newSeq[uint32](FbW * FbH)
  for y in 0 ..< FbH:
    let t = float32(y) / float32(FbH - 1)
    let bgR = uint32(236.0'f32 - t * 20.0'f32)
    let bgG = uint32(240.0'f32 - t * 18.0'f32)
    let bgB = uint32(246.0'f32 - t * 12.0'f32)
    for x in 0 ..< FbW:
      fb[y * FbW + x] = packRgba(bgR, bgG, bgB, 255'u32)

  # 1. Main elevated dialog card with asymmetric top/bottom radii + soft shadow + 1.5px inner border
  renderUiBox(fb, FbW, FbH, UiBox(
    cx: 80.0'f32, cy: 60.0'f32, hx: 56.0'f32, hy: 40.0'f32,
    radii: Vec4(tr: 14.0'f32, br: 6.0'f32, bl: 6.0'f32, tl: 14.0'f32),
    fillColor: ColorRGBA(r: 1.0'f32, g: 1.0'f32, b: 1.0'f32, a: 1.0'f32),
    borderColor: ColorRGBA(r: 0.80'f32, g: 0.84'f32, b: 0.90'f32, a: 1.0'f32),
    borderWidth: 1.5'f32,
    borderOffset: -0.75'f32,
    shadowColor: ColorRGBA(r: 0.06'f32, g: 0.09'f32, b: 0.16'f32, a: 0.35'f32),
    shadowOffsetX: 0.0'f32, shadowOffsetY: 6.0'f32,
    shadowSigma: 5.5'f32, shadowSpread: 1.0'f32
  ))

  # 2. Primary pill button with outer focus halo border
  renderUiBox(fb, FbW, FbH, UiBox(
    cx: 102.0'f32, cy: 78.0'f32, hx: 24.0'f32, hy: 11.0'f32,
    radii: Vec4(tr: 11.0'f32, br: 11.0'f32, bl: 11.0'f32, tl: 11.0'f32),
    fillColor: ColorRGBA(r: 0.15'f32, g: 0.39'f32, b: 0.92'f32, a: 1.0'f32),
    borderColor: ColorRGBA(r: 0.58'f32, g: 0.77'f32, b: 0.99'f32, a: 0.85'f32),
    borderWidth: 2.0'f32,
    borderOffset: 1.5'f32,
    shadowColor: ColorRGBA(r: 0.10'f32, g: 0.25'f32, b: 0.65'f32, a: 0.28'f32),
    shadowOffsetX: 0.0'f32, shadowOffsetY: 2.5'f32,
    shadowSigma: 3.0'f32, shadowSpread: 0.0'f32
  ))

  # 3. Secondary outline badge
  renderUiBox(fb, FbW, FbH, UiBox(
    cx: 54.0'f32, cy: 78.0'f32, hx: 18.0'f32, hy: 10.0'f32,
    radii: Vec4(tr: 5.0'f32, br: 5.0'f32, bl: 5.0'f32, tl: 5.0'f32),
    fillColor: ColorRGBA(r: 0.95'f32, g: 0.96'f32, b: 0.98'f32, a: 1.0'f32),
    borderColor: ColorRGBA(r: 0.40'f32, g: 0.45'f32, b: 0.55'f32, a: 1.0'f32),
    borderWidth: 1.25'f32,
    borderOffset: 0.0'f32,
    shadowColor: ColorRGBA(r: 0.0'f32, g: 0.0'f32, b: 0.0'f32, a: 0.0'f32),
    shadowOffsetX: 0.0'f32, shadowOffsetY: 0.0'f32,
    shadowSigma: 0.0'f32, shadowSpread: 0.0'f32
  ))

  # 4. Circular avatar / status dot with crisp white outer ring
  renderUiBox(fb, FbW, FbH, UiBox(
    cx: 42.0'f32, cy: 40.0'f32, hx: 10.0'f32, hy: 10.0'f32,
    radii: Vec4(tr: 10.0'f32, br: 10.0'f32, bl: 10.0'f32, tl: 10.0'f32),
    fillColor: ColorRGBA(r: 0.06'f32, g: 0.72'f32, b: 0.51'f32, a: 1.0'f32),
    borderColor: ColorRGBA(r: 1.0'f32, g: 1.0'f32, b: 1.0'f32, a: 1.0'f32),
    borderWidth: 2.0'f32,
    borderOffset: 1.0'f32,
    shadowColor: ColorRGBA(r: 0.0'f32, g: 0.0'f32, b: 0.0'f32, a: 0.20'f32),
    shadowOffsetX: 0.0'f32, shadowOffsetY: 2.0'f32,
    shadowSigma: 2.5'f32, shadowSpread: 0.0'f32
  ))

  var h = 14695981039346656037'u64
  for px in fb:
    h = fnv1aU64(h, uint64(px))
  h
