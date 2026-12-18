{.push checks: off.}

const
  LUT_MAX_DIM* = 33
  LUT_MAX_ENTRIES* = LUT_MAX_DIM * LUT_MAX_DIM * LUT_MAX_DIM

type
  RgbF* = object
    r*, g*, b*: float32

  CubeLut* = object
    dim*: int
    domainMin*: RgbF
    domainMax*: RgbF
    table*: array[LUT_MAX_ENTRIES, RgbF]

proc isSpace(c: char): bool {.inline.} =
  c == ' ' or c == '\t' or c == '\r'

proc startsWithAt(s: cstring, n: int, pos: int, kw: cstring, kwLen: int): bool =
  if pos + kwLen > n:
    return false
  for i in 0 ..< kwLen:
    if s[pos + i] != kw[i]:
      return false
  true

proc parseFloatAt(s: cstring, n: int, pos: var int, outVal: var float32): bool =
  while pos < n and isSpace(s[pos]):
    inc pos
  if pos >= n:
    return false

  var neg = false
  if s[pos] == '-':
    neg = true
    inc pos
  elif s[pos] == '+':
    inc pos

  var intPart = 0'f64
  var hasDigits = false
  while pos < n and s[pos] >= '0' and s[pos] <= '9':
    intPart = intPart * 10.0 + float64(ord(s[pos]) - ord('0'))
    hasDigits = true
    inc pos

  var fracPart = 0.0
  var fracDiv = 1.0
  if pos < n and s[pos] == '.':
    inc pos
    while pos < n and s[pos] >= '0' and s[pos] <= '9':
      fracPart = fracPart * 10.0 + float64(ord(s[pos]) - ord('0'))
      fracDiv *= 10.0
      hasDigits = true
      inc pos

  if not hasDigits:
    return false
  var v = intPart + fracPart / fracDiv
  if neg:
    v = -v
  outVal = float32(v)
  true

proc parseIntAt(s: cstring, n: int, pos: var int, outVal: var int): bool =
  while pos < n and isSpace(s[pos]):
    inc pos
  if pos >= n or s[pos] < '0' or s[pos] > '9':
    return false
  var v = 0
  while pos < n and s[pos] >= '0' and s[pos] <= '9':
    v = v * 10 + (ord(s[pos]) - ord('0'))
    inc pos
  outVal = v
  true

# Parses an Adobe .cube 3D LUT text specification into `lut`.
proc parseCubeText*(lut: var CubeLut, s: cstring, n: int): bool =
  lut.dim = 0
  lut.domainMin = RgbF(r: 0.0'f32, g: 0.0'f32, b: 0.0'f32)
  lut.domainMax = RgbF(r: 1.0'f32, g: 1.0'f32, b: 1.0'f32)

  var count = 0
  var pos = 0
  while pos < n:
    while pos < n and (isSpace(s[pos]) or s[pos] == '\n'):
      inc pos
    if pos >= n:
      break

    var lineEnd = pos
    while lineEnd < n and s[lineEnd] != '\n':
      inc lineEnd

    if s[pos] == '#':
      pos = lineEnd + 1
      continue

    if startsWithAt(s, lineEnd, pos, "TITLE", 5):
      pos = lineEnd + 1
      continue
    elif startsWithAt(s, lineEnd, pos, "LUT_3D_SIZE", 11):
      var p = pos + 11
      var d = 0
      if not parseIntAt(s, lineEnd, p, d) or d < 2 or d > LUT_MAX_DIM:
        return false
      lut.dim = d
      pos = lineEnd + 1
      continue
    elif startsWithAt(s, lineEnd, pos, "DOMAIN_MIN", 10):
      var p = pos + 10
      var r, g, b: float32
      if not parseFloatAt(s, lineEnd, p, r) or
         not parseFloatAt(s, lineEnd, p, g) or
         not parseFloatAt(s, lineEnd, p, b):
        return false
      lut.domainMin = RgbF(r: r, g: g, b: b)
      pos = lineEnd + 1
      continue
    elif startsWithAt(s, lineEnd, pos, "DOMAIN_MAX", 10):
      var p = pos + 10
      var r, g, b: float32
      if not parseFloatAt(s, lineEnd, p, r) or
         not parseFloatAt(s, lineEnd, p, g) or
         not parseFloatAt(s, lineEnd, p, b):
        return false
      lut.domainMax = RgbF(r: r, g: g, b: b)
      pos = lineEnd + 1
      continue
    else:
      var p = pos
      var r, g, b: float32
      if parseFloatAt(s, lineEnd, p, r) and
         parseFloatAt(s, lineEnd, p, g) and
         parseFloatAt(s, lineEnd, p, b):
        if count < LUT_MAX_ENTRIES:
          lut.table[count] = RgbF(r: r, g: g, b: b)
          inc count
      pos = lineEnd + 1

  lut.dim >= 2 and count == lut.dim * lut.dim * lut.dim

proc clamp01(x: float32): float32 {.inline.} =
  if x < 0.0'f32: 0.0'f32
  elif x > 1.0'f32: 1.0'f32
  else: x

proc smoothstep(x: float32): float32 {.inline.} =
  let t = clamp01(x)
  t * t * (3.0'f32 - 2.0'f32 * t)

# Generates a 33x33x33 film color-grading 3D LUT (identity, warm split-tone, or bleach bypass).
proc buildFilmLut33*(lut: var CubeLut, preset: int) =
  lut.dim = 33
  lut.domainMin = RgbF(r: 0.0'f32, g: 0.0'f32, b: 0.0'f32)
  lut.domainMax = RgbF(r: 1.0'f32, g: 1.0'f32, b: 1.0'f32)
  let inv = 1.0'f32 / 32.0'f32

  for bi in 0 ..< 33:
    let b = float32(bi) * inv
    for gi in 0 ..< 33:
      let g = float32(gi) * inv
      for ri in 0 ..< 33:
        let r = float32(ri) * inv
        let idx = (bi * 33 + gi) * 33 + ri
        if preset == 0:
          lut.table[idx] = RgbF(r: r, g: g, b: b)
        elif preset == 1:
          # Warm highlights / cool teal shadows film print curve + subtle matrix
          let luma = 0.2126'f32 * r + 0.7152'f32 * g + 0.0722'f32 * b
          let sr = r * 0.72'f32 + smoothstep(r) * 0.28'f32
          let sg = g * 0.75'f32 + smoothstep(g) * 0.25'f32
          let sb = b * 0.78'f32 + smoothstep(b) * 0.22'f32
          let shadow = (1.0'f32 - luma) * 0.07'f32
          let high = luma * 0.06'f32
          let orv = clamp01(sr * 1.03'f32 - sg * 0.02'f32 + high - shadow * 0.4'f32)
          let ogv = clamp01(sg * 1.01'f32 + shadow * 0.35'f32 + high * 0.25'f32)
          let obv = clamp01(sb * 0.96'f32 + shadow * 0.85'f32 - high * 0.55'f32)
          lut.table[idx] = RgbF(r: orv, g: ogv, b: obv)
        else:
          # High-contrast bleach-bypass desaturated look
          let luma = 0.299'f32 * r + 0.587'f32 * g + 0.114'f32 * b
          let cluma = smoothstep(luma)
          let mix = 0.48'f32
          let orv = clamp01(r * (1.0'f32 - mix) + cluma * mix * 1.04'f32)
          let ogv = clamp01(g * (1.0'f32 - mix) + cluma * mix * 1.01'f32)
          let obv = clamp01(b * (1.0'f32 - mix) + cluma * mix * 0.95'f32)
          lut.table[idx] = RgbF(r: orv, g: ogv, b: obv)
