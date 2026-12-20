## ASTC Color Endpoint Modes (CEM) Encoder, Decoder & Iterative Least-Squares Fitter
## Supports:
##   - CEM 6:  LDR RGB Base + Scale   (4 BISE integers)
##   - CEM 8:  LDR RGB Direct         (6 BISE integers)
##   - CEM 12: LDR RGBA Direct        (8 BISE integers)

import bise
import partitions

const
  CEM_LDR_RGB_BASE_SCALE* = 6
  CEM_LDR_RGB_DIRECT* = 8
  CEM_LDR_RGBA_DIRECT* = 12

type
  EndpointPair* = object
    e0*: array[4, uint8]
    e1*: array[4, uint8]

proc cemIntCount*(cem: int): int {.inline.} =
  case cem
  of CEM_LDR_RGB_BASE_SCALE: 4
  of CEM_LDR_RGB_DIRECT:     6
  of CEM_LDR_RGBA_DIRECT:    8
  else:                      6

proc clampU8(v: int): uint8 {.inline.} =
  if v < 0: 0'u8
  elif v > 255: 255'u8
  else: uint8(v)

proc clampF(v, lo, hi: float32): float32 {.inline.} =
  if v < lo: lo elif v > hi: hi else: v

proc sqrtF32(x: float32): float32 {.inline.} =
  if x <= 0.0'f32: return 0.0'f32
  var y = x * 0.5'f32 + 0.5'f32
  for _ in 0 ..< 6:
    y = 0.5'f32 * (y + x / y)
  y

proc decodeColorEndpoints*(cem: int, vals: openArray[uint8], offset: int, q: QuantMethod): EndpointPair =
  ## Exact ASTC spec endpoint decoding from BISE-decoded integer sequence.
  var v: array[8, int]
  let n = cemIntCount(cem)
  for i in 0 ..< n:
    v[i] = int(unquantizeColor(vals[offset + i], q))

  case cem
  of CEM_LDR_RGB_BASE_SCALE:
    let scale = v[3]
    result.e1 = [uint8(v[0]), uint8(v[1]), uint8(v[2]), 255'u8]
    result.e0 = [
      uint8((v[0] * scale) shr 8),
      uint8((v[1] * scale) shr 8),
      uint8((v[2] * scale) shr 8),
      255'u8
    ]
  of CEM_LDR_RGB_DIRECT:
    let s0 = v[0] + v[2] + v[4]
    let s1 = v[1] + v[3] + v[5]
    if s1 >= s0:
      result.e0 = [uint8(v[0]), uint8(v[2]), uint8(v[4]), 255'u8]
      result.e1 = [uint8(v[1]), uint8(v[3]), uint8(v[5]), 255'u8]
    else:
      # Blue contraction decode per ASTC spec Section C.2.14
      result.e0 = [
        uint8((v[1] + v[5]) shr 1),
        uint8((v[3] + v[5]) shr 1),
        uint8(v[5]),
        255'u8
      ]
      result.e1 = [
        uint8((v[0] + v[4]) shr 1),
        uint8((v[2] + v[4]) shr 1),
        uint8(v[4]),
        255'u8
      ]
  of CEM_LDR_RGBA_DIRECT:
    let s0 = v[0] + v[2] + v[4]
    let s1 = v[1] + v[3] + v[5]
    if s1 >= s0:
      result.e0 = [uint8(v[0]), uint8(v[2]), uint8(v[4]), uint8(v[6])]
      result.e1 = [uint8(v[1]), uint8(v[3]), uint8(v[5]), uint8(v[7])]
    else:
      result.e0 = [
        uint8((v[1] + v[5]) shr 1),
        uint8((v[3] + v[5]) shr 1),
        uint8(v[5]),
        uint8(v[7])
      ]
      result.e1 = [
        uint8((v[0] + v[4]) shr 1),
        uint8((v[2] + v[4]) shr 1),
        uint8(v[4]),
        uint8(v[6])
      ]
  else:
    result.e0 = [0'u8, 0'u8, 0'u8, 255'u8]
    result.e1 = [255'u8, 255'u8, 255'u8, 255'u8]

proc encodeColorEndpoints*(
  cem: int,
  ep: EndpointPair,
  q: QuantMethod,
  dst: var openArray[uint8],
  offset: int
) =
  ## Quantize EndpointPair into BISE integer sequence matching decodeColorEndpoints.
  var e0 = ep.e0
  var e1 = ep.e1

  # Ensure sum(e1.rgb) >= sum(e0.rgb) for direct modes so standard non-contracted branch is taken
  if cem == CEM_LDR_RGB_DIRECT or cem == CEM_LDR_RGBA_DIRECT:
    let s0 = int(e0[0]) + int(e0[1]) + int(e0[2])
    let s1 = int(e1[0]) + int(e1[1]) + int(e1[2])
    if s1 < s0:
      let tmp = e0
      e0 = e1
      e1 = tmp

  case cem
  of CEM_LDR_RGB_BASE_SCALE:
    # e1 is base RGB, e0 ~ e1 * scale / 256
    let b0 = max(int(e1[0]), int(e0[0]))
    let b1 = max(int(e1[1]), int(e0[1]))
    let b2 = max(int(e1[2]), int(e0[2]))
    var num = int(e0[0]) * b0 + int(e0[1]) * b1 + int(e0[2]) * b2
    var den = b0 * b0 + b1 * b1 + b2 * b2
    let scale = if den > 0: min(255, (num * 256 + (den shr 1)) div den) else: 255
    dst[offset + 0] = quantizeColor(b0, q)
    dst[offset + 1] = quantizeColor(b1, q)
    dst[offset + 2] = quantizeColor(b2, q)
    dst[offset + 3] = quantizeColor(scale, q)

  of CEM_LDR_RGB_DIRECT:
    dst[offset + 0] = quantizeColor(int(e0[0]), q)
    dst[offset + 1] = quantizeColor(int(e1[0]), q)
    dst[offset + 2] = quantizeColor(int(e0[1]), q)
    dst[offset + 3] = quantizeColor(int(e1[1]), q)
    dst[offset + 4] = quantizeColor(int(e0[2]), q)
    dst[offset + 5] = quantizeColor(int(e1[2]), q)

  of CEM_LDR_RGBA_DIRECT:
    dst[offset + 0] = quantizeColor(int(e0[0]), q)
    dst[offset + 1] = quantizeColor(int(e1[0]), q)
    dst[offset + 2] = quantizeColor(int(e0[1]), q)
    dst[offset + 3] = quantizeColor(int(e1[1]), q)
    dst[offset + 4] = quantizeColor(int(e0[2]), q)
    dst[offset + 5] = quantizeColor(int(e1[2]), q)
    dst[offset + 6] = quantizeColor(int(e0[3]), q)
    dst[offset + 7] = quantizeColor(int(e1[3]), q)
  else:
    discard

proc fitPartitionEndpoints*(
  texels: BlockTexels,
  partMask: uint16,
  targetPart: int,
  cem: int,
  weightQuant: QuantMethod,
  colorQuant: QuantMethod,
  outEncodedInts: var openArray[uint8],
  intOffset: int,
  outWeights: var array[16, uint8]
): EndpointPair =
  ## PCA principal-axis endpoint initialization + 2 iterations of closed-form
  ## least-squares endpoint refinement + BISE endpoint quantization + optimal
  ## discrete weight selection for all texels belonging to `targetPart`.
  var idxs: array[16, int]
  var cnt = 0
  for i in 0 ..< 16:
    let p = int((partMask shr i) and 1'u16)
    if p == targetPart:
      idxs[cnt] = i
      inc cnt

  if cnt == 0:
    result.e0 = [0'u8, 0'u8, 0'u8, 255'u8]
    result.e1 = [255'u8, 255'u8, 255'u8, 255'u8]
    encodeColorEndpoints(cem, result, colorQuant, outEncodedInts, intOffset)
    return decodeColorEndpoints(cem, outEncodedInts, intOffset, colorQuant)

  let useAlpha = (cem == CEM_LDR_RGBA_DIRECT)
  let chCount = if useAlpha: 4 else: 3

  # 1. Mean color
  var mean: array[4, float32]
  for k in 0 ..< cnt:
    let t = texels[idxs[k]]
    for c in 0 ..< 4:
      mean[c] += float32(t[c])
  let invN = 1.0'f32 / float32(cnt)
  for c in 0 ..< 4:
    mean[c] *= invN

  # 2. 4x4 symmetric covariance + power iteration for principal color axis
  var cov: array[16, float32]
  for k in 0 ..< cnt:
    let t = texels[idxs[k]]
    var d: array[4, float32]
    for c in 0 ..< chCount:
      d[c] = float32(t[c]) - mean[c]
    for r in 0 ..< chCount:
      for c in 0 ..< chCount:
        cov[r * 4 + c] += d[r] * d[c]

  var axis: array[4, float32] = [0.577'f32, 0.577'f32, 0.577'f32, if useAlpha: 0.25'f32 else: 0.0'f32]
  for _ in 0 ..< 8:
    var nxt: array[4, float32]
    for r in 0 ..< chCount:
      var s = 0.0'f32
      for c in 0 ..< chCount:
        s += cov[r * 4 + c] * axis[c]
      nxt[r] = s
    var normSq = 0.0'f32
    for r in 0 ..< chCount:
      normSq += nxt[r] * nxt[r]
    if normSq > 1.0e-6'f32:
      let invNorm = 1.0'f32 / sqrtF32(normSq)
      for r in 0 ..< chCount:
        axis[r] = nxt[r] * invNorm
    else:
      break

  # 3. Initial endpoint bounds by projecting partition texels onto principal axis
  var minP = 1.0e9'f32
  var maxP = -1.0e9'f32
  for k in 0 ..< cnt:
    let t = texels[idxs[k]]
    var p = 0.0'f32
    for c in 0 ..< chCount:
      p += (float32(t[c]) - mean[c]) * axis[c]
    if p < minP: minP = p
    if p > maxP: maxP = p

  var f0, f1: array[4, float32]
  for c in 0 ..< 4:
    if c < chCount:
      f0[c] = clampF(mean[c] + minP * axis[c], 0.0'f32, 255.0'f32)
      f1[c] = clampF(mean[c] + maxP * axis[c], 0.0'f32, 255.0'f32)
    else:
      f0[c] = 255.0'f32
      f1[c] = 255.0'f32

  # 4. Two iterations of quantized-weight projection + closed-form least-squares endpoint update
  for _ in 0 ..< 2:
    var dir: array[4, float32]
    var dirLenSq = 0.0'f32
    for c in 0 ..< chCount:
      dir[c] = f1[c] - f0[c]
      dirLenSq += dir[c] * dir[c]
    if dirLenSq < 1.0'f32:
      break

    var aa = 0.0'f32
    var ab = 0.0'f32
    var bb = 0.0'f32
    var rhs0, rhs1: array[4, float32]

    for k in 0 ..< cnt:
      let t = texels[idxs[k]]
      var dot = 0.0'f32
      for c in 0 ..< chCount:
        dot += (float32(t[c]) - f0[c]) * dir[c]
      let wNorm = clampF(dot / dirLenSq, 0.0'f32, 1.0'f32)
      let qIdx = quantizeWeight(int(wNorm * 64.0'f32 + 0.5'f32), weightQuant)
      let w = float32(unquantizeWeight(qIdx, weightQuant)) * (1.0'f32 / 64.0'f32)
      let omw = 1.0'f32 - w
      aa += omw * omw
      ab += omw * w
      bb += w * w
      for c in 0 ..< chCount:
        let tv = float32(t[c])
        rhs0[c] += omw * tv
        rhs1[c] += w * tv

    let det = aa * bb - ab * ab
    if det > 1.0e-4'f32:
      let invDet = 1.0'f32 / det
      for c in 0 ..< chCount:
        f0[c] = clampF((bb * rhs0[c] - ab * rhs1[c]) * invDet, 0.0'f32, 255.0'f32)
        f1[c] = clampF((aa * rhs1[c] - ab * rhs0[c]) * invDet, 0.0'f32, 255.0'f32)

  # 5. Quantize endpoints into BISE integers and decode exact reconstructed endpoints
  var rawEp: EndpointPair
  for c in 0 ..< 4:
    rawEp.e0[c] = clampU8(int(f0[c] + 0.5'f32))
    rawEp.e1[c] = clampU8(int(f1[c] + 0.5'f32))

  encodeColorEndpoints(cem, rawEp, colorQuant, outEncodedInts, intOffset)
  result = decodeColorEndpoints(cem, outEncodedInts, intOffset, colorQuant)

  # 6. Select optimal discrete BISE weight index for each texel against decoded endpoints
  var d0 = int(result.e1[0]) - int(result.e0[0])
  var d1 = int(result.e1[1]) - int(result.e0[1])
  var d2 = int(result.e1[2]) - int(result.e0[2])
  var d3 = if useAlpha: int(result.e1[3]) - int(result.e0[3]) else: 0
  let lenSq = d0 * d0 + d1 * d1 + d2 * d2 + d3 * d3

  for k in 0 ..< cnt:
    let idx = idxs[k]
    if lenSq == 0:
      outWeights[idx] = 0'u8
    else:
      let t = texels[idx]
      var dot = (int(t[0]) - int(result.e0[0])) * d0 +
                (int(t[1]) - int(result.e0[1])) * d1 +
                (int(t[2]) - int(result.e0[2])) * d2
      if useAlpha:
        dot += (int(t[3]) - int(result.e0[3])) * d3
      var w64 = (dot * 64 + (lenSq shr 1)) div lenSq
      if w64 < 0: w64 = 0
      elif w64 > 64: w64 = 64
      outWeights[idx] = quantizeWeight(w64, weightQuant)
