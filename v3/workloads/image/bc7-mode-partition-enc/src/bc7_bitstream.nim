# Spec-Exact 128-bit DirectX BC7 (BPTC) Bitstream Writer & Modes 0-7 Decoder

import bc7_tables

type
  Bc7Block* = array[16, uint8]
  BitWriter* = object
    data*: Bc7Block
    pos*: int32

  BitReader* = object
    data*: Bc7Block
    pos*: int32

  Bc7EncodedParams* = object
    mode*: int32
    part*: int32
    rot*: int32
    idxSel*: int32
    epQ*: array[3, array[2, array[4, int32]]] # [subset][ep0/1][R/G/B/A] quantized
    pbits*: array[6, int32]
    idx*: array[16, uint8]
    idx2*: array[16, uint8]

proc putBits*(w: var BitWriter, val, nbits: int32) {.inline.} =
  for b in 0 ..< nbits:
    if ((val shr b) and 1) != 0:
      let byteIdx = w.pos shr 3
      let bitIdx = w.pos and 7
      w.data[byteIdx] = w.data[byteIdx] or uint8(1 shl bitIdx)
    w.pos += 1

proc getBits*(r: var BitReader, nbits: int32): int32 {.inline.} =
  var v = 0'i32
  for b in 0 ..< nbits:
    let byteIdx = r.pos shr 3
    let bitIdx = r.pos and 7
    if ((int32(r.data[byteIdx]) shr bitIdx) and 1) != 0:
      v = v or (1'i32 shl b)
    r.pos += 1
  return v

# Pack validated BC7 parameters into an exact 128-bit (16-byte) BPTC block
proc packBc7Block*(p: Bc7EncodedParams): Bc7Block =
  var w: BitWriter
  let d = MODE_DESC[p.mode]

  # 1. Mode bit prefix: `mode` zeroes followed by a single 1
  w.putBits(1'i32 shl p.mode, p.mode + 1)

  # 2. Partition index
  if d.pb > 0:
    w.putBits(p.part, d.pb)

  # 3. Rotation & index selection
  if d.rb > 0:
    w.putBits(p.rot, d.rb)
  if d.isb > 0:
    w.putBits(p.idxSel, 1)

  # 4. Color endpoints in channel-major order (R, G, B)
  for c in 0 ..< 3:
    for s in 0 ..< d.ns:
      w.putBits(p.epQ[s][0][c], d.cb)
      w.putBits(p.epQ[s][1][c], d.cb)

  # 5. Alpha endpoints
  if d.ab > 0:
    for s in 0 ..< d.ns:
      w.putBits(p.epQ[s][0][3], d.ab)
      w.putBits(p.epQ[s][1][3], d.ab)

  # 6. Endpoint or shared P-bits
  if d.epb > 0:
    for s in 0 ..< d.ns:
      w.putBits(p.pbits[s * 2], 1)
      w.putBits(p.pbits[s * 2 + 1], 1)
  elif d.spb > 0:
    for s in 0 ..< d.ns:
      w.putBits(p.pbits[s], 1)

  # 7. Primary indices (anchor pixels omit MSB)
  for i in 0 ..< 16:
    let bits = if isAnchor(d.ns, p.part, i): d.ib - 1 else: d.ib
    w.putBits(int32(p.idx[i]), bits)

  # 8. Secondary indices (Modes 4 & 5, pixel 0 omits MSB)
  if d.ib2 > 0:
    for i in 0 ..< 16:
      let bits = if i == 0: d.ib2 - 1 else: d.ib2
      w.putBits(int32(p.idx2[i]), bits)

  return w.data

# Full spec-compliant DirectX BC7 (Modes 0..7) decoder -> 4x4 RGBA8 block (64 bytes)
proc decodeBc7Block*(blk: Bc7Block, outRgba: var array[64, uint8]) =
  var r: BitReader
  r.data = blk
  r.pos = 0

  # Detect mode from leading zero bits
  var mode = 0'i32
  while mode < 8 and r.getBits(1) == 0:
    mode += 1
  if mode >= 8:
    for i in 0 ..< 64: outRgba[i] = 0'u8
    return

  let d = MODE_DESC[mode]
  let part = if d.pb > 0: r.getBits(d.pb) else: 0'i32
  let rot = if d.rb > 0: r.getBits(d.rb) else: 0'i32
  let idxSel = if d.isb > 0: r.getBits(1) else: 0'i32

  var epQ: array[3, array[2, array[4, int32]]]
  for c in 0 ..< 3:
    for s in 0 ..< d.ns:
      epQ[s][0][c] = r.getBits(d.cb)
      epQ[s][1][c] = r.getBits(d.cb)

  if d.ab > 0:
    for s in 0 ..< d.ns:
      epQ[s][0][3] = r.getBits(d.ab)
      epQ[s][1][3] = r.getBits(d.ab)

  var pbits: array[6, int32]
  if d.epb > 0:
    for s in 0 ..< d.ns:
      pbits[s * 2] = r.getBits(1)
      pbits[s * 2 + 1] = r.getBits(1)
  elif d.spb > 0:
    for s in 0 ..< d.ns:
      let pb = r.getBits(1)
      pbits[s * 2] = pb
      pbits[s * 2 + 1] = pb

  # Unquantize endpoints to 8-bit RGBA
  var ep8: array[3, array[2, array[4, uint8]]]
  let hasP = (d.epb > 0) or (d.spb > 0)
  let cPrec = d.cb + (if hasP: 1 else: 0)
  let aPrec = d.ab + (if hasP: 1 else: 0)

  for s in 0 ..< d.ns:
    for e in 0 ..< 2:
      let pb = pbits[s * 2 + e]
      for c in 0 ..< 3:
        let raw = if hasP: (epQ[s][e][c] shl 1) or pb else: epQ[s][e][c]
        ep8[s][e][c] = unquantizeChannel(raw, cPrec)
      if d.ab > 0:
        let rawA = if hasP: (epQ[s][e][3] shl 1) or pb else: epQ[s][e][3]
        ep8[s][e][3] = unquantizeChannel(rawA, aPrec)
      else:
        ep8[s][e][3] = 255'u8

  # Read primary & secondary index streams
  var idx1: array[16, int32]
  var idx2: array[16, int32]
  for i in 0 ..< 16:
    let bits = if isAnchor(d.ns, part, i): d.ib - 1 else: d.ib
    idx1[i] = r.getBits(bits)
  if d.ib2 > 0:
    for i in 0 ..< 16:
      let bits = if i == 0: d.ib2 - 1 else: d.ib2
      idx2[i] = r.getBits(bits)

  # Reconstruct 16 RGBA8 pixels
  for i in 0 ..< 16:
    let s =
      if d.ns == 1: 0'i32
      elif d.ns == 2: int32(P2[part][i])
      else: int32(P3[part][i])

    var wc, wa: int32
    if d.ib2 == 0:
      wc = getWeight(d.ib, idx1[i])
      wa = wc
    elif mode == 4 and idxSel == 1:
      wc = getWeight(d.ib2, idx2[i]) # 3-bit for color
      wa = getWeight(d.ib, idx1[i])  # 2-bit for alpha
    else:
      wc = getWeight(d.ib, idx1[i])  # 2-bit for color
      wa = getWeight(d.ib2, idx2[i]) # 2/3-bit for alpha

    var rr = interpChannel(ep8[s][0][0], ep8[s][1][0], wc)
    var gg = interpChannel(ep8[s][0][1], ep8[s][1][1], wc)
    var bb = interpChannel(ep8[s][0][2], ep8[s][1][2], wc)
    var aa = interpChannel(ep8[s][0][3], ep8[s][1][3], wa)

    # Inverse channel rotation for Modes 4 & 5
    if rot == 1:
      let t = rr; rr = aa; aa = t
    elif rot == 2:
      let t = gg; gg = aa; aa = t
    elif rot == 3:
      let t = bb; bb = aa; aa = t

    outRgba[i * 4 + 0] = rr
    outRgba[i * 4 + 1] = gg
    outRgba[i * 4 + 2] = bb
    outRgba[i * 4 + 3] = aa
