proc roundI32(v: float32): int32 {.inline.} =
  if v >= 0.0'f32: int32(v + 0.5'f32) else: int32(v - 0.5'f32)

proc fp32ToFp16*(v: float32): uint16 =
  let bits = cast[uint32](v)
  let sign = (bits shr 16) and 0x8000'u32
  let exp = int32((bits shr 23) and 0xFF'u32) - 127
  let mant = bits and 0x7FFFFF'u32
  if exp > 15:
    return uint16(sign or 0x7BFF'u32)
  if exp < -14:
    if exp < -24:
      return uint16(sign)
    let m = (mant or 0x800000'u32) shr uint32(-14 - exp + 13)
    return uint16(sign or m)
  let hExp = uint32(exp + 15) shl 10
  let hMant = mant shr 13
  uint16(sign or hExp or hMant)

proc fp16ToFp32*(h: uint16): float32 =
  let sign = (uint32(h) and 0x8000'u32) shl 16
  let exp = (uint32(h) shr 10) and 0x1F'u32
  let mant = uint32(h) and 0x3FF'u32
  if exp == 0'u32:
    if mant == 0'u32:
      return cast[float32](sign)
    var m = mant
    var e = -14'i32
    while (m and 0x400'u32) == 0'u32:
      m = m shl 1
      e -= 1
    m = m and 0x3FF'u32
    let fExp = uint32(e + 127) shl 23
    return cast[float32](sign or fExp or (m shl 13))
  elif exp == 31'u32:
    return cast[float32](sign or 0x7F800000'u32 or (mant shl 13))
  let fExp = (exp + 112'u32) shl 23
  cast[float32](sign or fExp or (mant shl 13))

type
  QuantMatrixInt4* = object
    rows*: int32
    cols*: int32
    groupSize*: int32
    numGroups*: int32
    packedW*: seq[uint8]    # [rows * (cols / 2)] two nibbles per byte
    scalesFp16*: seq[uint16] # [rows * numGroups]
    zerosU8*: seq[uint8]     # [rows * numGroups] in [0..15]

proc quantizeInt4Groupwise*(w: seq[float32], rows, cols, groupSize: int32): QuantMatrixInt4 =
  let numGroups = cols div groupSize
  var qm = QuantMatrixInt4(
    rows: rows,
    cols: cols,
    groupSize: groupSize,
    numGroups: numGroups,
    packedW: newSeq[uint8](int(rows * (cols div 2))),
    scalesFp16: newSeq[uint16](int(rows * numGroups)),
    zerosU8: newSeq[uint8](int(rows * numGroups))
  )

  for r in 0 ..< int(rows):
    for g in 0 ..< int(numGroups):
      let baseIdx = r * int(cols) + g * int(groupSize)
      var mn = w[baseIdx]
      var mx = w[baseIdx]
      for k in 1 ..< int(groupSize):
        let v = w[baseIdx + k]
        if v < mn: mn = v
        if v > mx: mx = v
      var span = mx - mn
      if span < 1e-6'f32: span = 1e-6'f32
      let scaleF = span / 15.0'f32
      let scaleH = fp32ToFp16(scaleF)
      let scaleEff = max(1e-7'f32, fp16ToFp32(scaleH))
      var zp = roundI32(-mn / scaleEff)
      if zp < 0: zp = 0
      if zp > 15: zp = 15

      let gIdx = r * int(numGroups) + g
      qm.scalesFp16[gIdx] = scaleH
      qm.zerosU8[gIdx] = uint8(zp)

      let packBase = r * int(cols div 2) + g * int(groupSize div 2)
      for k in 0 ..< int(groupSize div 2):
        let v0 = w[baseIdx + 2 * k]
        let v1 = w[baseIdx + 2 * k + 1]
        var q0 = roundI32(v0 / scaleEff) + zp
        var q1 = roundI32(v1 / scaleEff) + zp
        if q0 < 0: q0 = 0
        if q0 > 15: q0 = 15
        if q1 < 0: q1 = 0
        if q1 > 15: q1 = 15
        qm.packedW[packBase + k] = uint8((q0 and 0xF) or ((q1 and 0xF) shl 4))
  qm
