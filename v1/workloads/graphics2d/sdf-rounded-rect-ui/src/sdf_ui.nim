{.push checks: off.}

proc sqrtf32(x: float32): float32 {.importc: "sqrtf", header: "<math.h>".}
proc expf32(x: float32): float32 {.importc: "expf", header: "<math.h>".}

type
  Vec4* = object
    tr*, br*, bl*, tl*: float32

  ColorRGBA* = object
    r*, g*, b*, a*: float32

  UiBox* = object
    cx*, cy*: float32
    hx*, hy*: float32
    radii*: Vec4
    fillColor*: ColorRGBA
    borderColor*: ColorRGBA
    borderWidth*: float32
    borderOffset*: float32 # <0 inner, 0 centered, >0 outer
    shadowColor*: ColorRGBA
    shadowOffsetX*, shadowOffsetY*: float32
    shadowSigma*: float32
    shadowSpread*: float32

proc clamp01(x: float32): float32 {.inline.} =
  if x < 0.0'f32: 0.0'f32
  elif x > 1.0'f32: 1.0'f32
  else: x

proc smoothstep(edge0, edge1, x: float32): float32 {.inline.} =
  let t = clamp01((x - edge0) / (edge1 - edge0))
  t * t * (3.0'f32 - 2.0'f32 * t)

proc erfApprox(x: float32): float32 {.inline.} =
  # Abramowitz & Stegun 7.1.26 rational approximation
  let sign = if x < 0.0'f32: -1.0'f32 else: 1.0'f32
  let ax = if x < 0.0'f32: -x else: x
  let t = 1.0'f32 / (1.0'f32 + 0.3275911'f32 * ax)
  let poly = (((((1.061405429'f32 * t - 1.453152027'f32) * t) + 1.421413741'f32) * t - 0.284496736'f32) * t + 0.254829592'f32) * t
  let y = 1.0'f32 - poly * expf32(-ax * ax)
  sign * y

proc sdRoundedBox*(px, py, hx, hy: float32, r: Vec4): float32 {.inline.} =
  let cornerR =
    if px >= 0.0'f32:
      (if py >= 0.0'f32: r.br else: r.tr)
    else:
      (if py >= 0.0'f32: r.bl else: r.tl)
  let maxR = if hx < hy: hx else: hy
  let rc = if cornerR > maxR: maxR else: (if cornerR < 0.0'f32: 0.0'f32 else: cornerR)
  let ax = if px < 0.0'f32: -px else: px
  let ay = if py < 0.0'f32: -py else: py
  let qx = ax - hx + rc
  let qy = ay - hy + rc
  let mx = if qx > 0.0'f32: qx else: 0.0'f32
  let my = if qy > 0.0'f32: qy else: 0.0'f32
  let maxQ = if qx > qy: qx else: qy
  let inside = if maxQ < 0.0'f32: maxQ else: 0.0'f32
  sqrtf32(mx * mx + my * my) + inside - rc

proc gaussianRoundedBoxShadow*(px, py, hx, hy: float32, r: Vec4, sigma: float32): float32 =
  if sigma <= 0.05'f32:
    let d = sdRoundedBox(px, py, hx, hy, r)
    return smoothstep(0.5'f32, -0.5'f32, d)

  # Analytical Gaussian error-function integral modulated by per-quadrant corner radius
  let cornerR =
    if px >= 0.0'f32:
      (if py >= 0.0'f32: r.br else: r.tr)
    else:
      (if py >= 0.0'f32: r.bl else: r.tl)
  let minHalf = if hx < hy: hx else: hy
  let rc = if cornerR > minHalf: minHalf else: cornerR

  # Evan Wallace analytical blurred rounded box shadow via 1D Gaussian slice integration
  let invSqrt2Sig = 1.0'f32 / (1.41421356'f32 * sigma)
  let low = py - hy
  let high = py + hy

  # 5-point Gauss-Legendre integration over clamped vertical window [-3*sigma, +3*sigma]
  let wStart = if low > -3.0'f32 * sigma: low else: -3.0'f32 * sigma
  let wEnd = if high < 3.0'f32 * sigma: high else: 3.0'f32 * sigma
  if wStart >= wEnd:
    return 0.0'f32

  const nodes = [-0.90617985'f32, -0.53846931'f32, 0.0'f32, 0.53846931'f32, 0.90617985'f32]
  const weights = [0.23692689'f32, 0.47862867'f32, 0.56888889'f32, 0.47862867'f32, 0.23692689'f32]
  let halfSpan = 0.5'f32 * (wEnd - wStart)
  let mid = 0.5'f32 * (wEnd + wStart)
  let normGauss = 0.39894228'f32 / sigma

  var accum = 0.0'f32
  for i in 0 ..< 5:
    let dy = mid + halfSpan * nodes[i]
    let yBox = py - dy
    let absY = if yBox < 0.0'f32: -yBox else: yBox
    let yEdge = hy - rc
    var halfW = hx
    if absY > yEdge and rc > 0.0'f32:
      let t = absY - yEdge
      if t < rc:
        halfW = (hx - rc) + sqrtf32(rc * rc - t * t)
      else:
        halfW = hx - rc
    let xIntegral = 0.5'f32 * (erfApprox((px + halfW) * invSqrt2Sig) - erfApprox((px - halfW) * invSqrt2Sig))
    let g = normGauss * expf32(-0.5'f32 * (dy / sigma) * (dy / sigma))
    accum += weights[i] * xIntegral * g

  clamp01(accum * halfSpan)

proc blendPremulOver(dst: var ColorRGBA, src: ColorRGBA) {.inline.} =
  let sa = clamp01(src.a)
  let invSa = 1.0'f32 - sa
  dst.r = src.r * sa + dst.r * invSa
  dst.g = src.g * sa + dst.g * invSa
  dst.b = src.b * sa + dst.b * invSa
  dst.a = sa + dst.a * invSa

proc renderUiBox*(fb: var seq[uint32], w, h: int, box: UiBox) =
  let pad = box.shadowSigma * 3.2'f32 + box.shadowSpread + box.borderWidth + 4.0'f32
  let minX = max(0, int(box.cx - box.hx - pad + (if box.shadowOffsetX < 0.0'f32: box.shadowOffsetX else: 0.0'f32)))
  let maxX = min(w - 1, int(box.cx + box.hx + pad + (if box.shadowOffsetX > 0.0'f32: box.shadowOffsetX else: 0.0'f32)))
  let minY = max(0, int(box.cy - box.hy - pad + (if box.shadowOffsetY < 0.0'f32: box.shadowOffsetY else: 0.0'f32)))
  let maxY = min(h - 1, int(box.cy + box.hy + pad + (if box.shadowOffsetY > 0.0'f32: box.shadowOffsetY else: 0.0'f32)))

  let hasShadow = box.shadowColor.a > 0.001'f32
  let hasBorder = box.borderWidth > 0.01'f32 and box.borderColor.a > 0.001'f32
  let halfBw = 0.5'f32 * box.borderWidth

  for y in minY .. maxY:
    let fy = float32(y) + 0.5'f32
    let rowBase = y * w
    for x in minX .. maxX:
      let fx = float32(x) + 0.5'f32
      let packed = fb[rowBase + x]
      var dst = ColorRGBA(
        r: float32(packed and 0xff'u32) / 255.0'f32,
        g: float32((packed shr 8) and 0xff'u32) / 255.0'f32,
        b: float32((packed shr 16) and 0xff'u32) / 255.0'f32,
        a: float32((packed shr 24) and 0xff'u32) / 255.0'f32
      )

      if hasShadow:
        let sx = fx - (box.cx + box.shadowOffsetX)
        let sy = fy - (box.cy + box.shadowOffsetY)
        let sa = gaussianRoundedBoxShadow(
          sx, sy,
          box.hx + box.shadowSpread,
          box.hy + box.shadowSpread,
          box.radii,
          box.shadowSigma
        )
        if sa > 0.001'f32:
          var sh = box.shadowColor
          sh.a *= sa
          blendPremulOver(dst, sh)

      let px = fx - box.cx
      let py = fy - box.cy
      let d = sdRoundedBox(px, py, box.hx, box.hy, box.radii)

      let fillCov = smoothstep(0.5'f32, -0.5'f32, d)
      if fillCov > 0.001'f32:
        var fc = box.fillColor
        fc.a *= fillCov
        blendPremulOver(dst, fc)

      if hasBorder:
        let bd = d - box.borderOffset
        let absBd = if bd < 0.0'f32: -bd else: bd
        let borderCov = smoothstep(0.5'f32, -0.5'f32, absBd - halfBw)
        if borderCov > 0.001'f32:
          var bc = box.borderColor
          bc.a *= borderCov
          blendPremulOver(dst, bc)

      let r8 = uint32(clamp01(dst.r) * 255.0'f32 + 0.5'f32)
      let g8 = uint32(clamp01(dst.g) * 255.0'f32 + 0.5'f32)
      let b8 = uint32(clamp01(dst.b) * 255.0'f32 + 0.5'f32)
      let a8 = uint32(clamp01(dst.a) * 255.0'f32 + 0.5'f32)
      fb[rowBase + x] = r8 or (g8 shl 8) or (b8 shl 16) or (a8 shl 24)
