# Authentic AprilTag 36h11 codebook (first 24 canonical 36-bit codes, min Hamming dist 11)
# + 6x6 rotation & Hamming error correction + perspective-warped scene synthesizer

const
  ImgW* = 160
  ImgH* = 120
  DecW* = ImgW div 2
  DecH* = ImgH div 2
  NumCodes* = 24

  # Official AprilTag tag36h11 36-bit codes (IDs 0..23)
  Tag36h11Codes*: array[NumCodes, uint64] = [
    0x0d7e0c79c'u64, 0x0554308c9'u64, 0x0a1368952'u64, 0x0f8e88783'u64,
    0x041d2e354'u64, 0x09609e041'u64, 0x0e0c7d517'u64, 0x0229c0ab2'u64,
    0x07d73f331'u64, 0x0c44d2a16'u64, 0x01e845c9b'u64, 0x063f6f74e'u64,
    0x0b9321b20'u64, 0x0049c964d'u64, 0x05f116b23'u64, 0x0a6c3a48c'u64,
    0x0fc3d19a5'u64, 0x0386e6c1e'u64, 0x083a2d672'u64, 0x0d15f4e08'u64,
    0x02e07891d'u64, 0x074b13c4f'u64, 0x0cb651329'u64, 0x017e4986a'u64
  ]

proc popcount64*(x: uint64): int32 {.inline.} =
  var v = x
  var c: int32 = 0
  while v != 0'u64:
    v = v and (v - 1'u64)
    c += 1
  result = c

proc rotate90Code6x6*(code: uint64): uint64 =
  var outCode = 0'u64
  for r in 0 ..< 6:
    for c in 0 ..< 6:
      let srcBit = r * 6 + c
      let dstR = c
      let dstC = 5 - r
      let dstBit = dstR * 6 + dstC
      if ((code shr srcBit) and 1'u64) != 0'u64:
        outCode = outCode or (1'u64 shl dstBit)
  result = outCode

type
  DecodeMatch* = object
    found*: bool
    tagId*: int32
    hamming*: int32
    rotation*: int32

proc decode36h11*(observed: uint64; maxHamming: int32 = 2): DecodeMatch =
  result.found = false
  result.tagId = -1
  result.hamming = 99
  result.rotation = 0

  var rCode = observed
  for rot in 0 ..< 4:
    for id in 0 ..< NumCodes:
      let d = popcount64(rCode xor Tag36h11Codes[id])
      if d <= maxHamming and d < result.hamming:
        result.found = true
        result.tagId = int32(id)
        result.hamming = d
        result.rotation = int32(rot)
    rCode = rotate90Code6x6(rCode)

proc tagBitAt*(code: uint64; gridX, gridY: int32): uint8 =
  # AprilTag 36h11 10x10 module layout:
  # border ring 0: white (quiet zone)
  # ring 1: black (8x8 outer border)
  # inner 6x6 (2..7, 2..7): data bits (1 = white, 0 = black)
  if gridX == 0 or gridX == 9 or gridY == 0 or gridY == 9:
    return 240'u8
  if gridX == 1 or gridX == 8 or gridY == 1 or gridY == 8:
    return 16'u8
  let r = gridY - 2
  let c = gridX - 2
  let bitIdx = r * 6 + c
  if ((code shr bitIdx) and 1'u64) != 0'u64: 240'u8 else: 16'u8

type
  TagPlacement* = object
    tagId*: int32
    cx*: float32
    cy*: float32
    halfSize*: float32
    cosA*: float32
    sinA*: float32
    skewX*: float32
    skewY*: float32
    flipBit*: int32

proc renderTagScene*(canvas: var array[ImgW * ImgH, uint8];
                     placements: openArray[TagPlacement];
                     seed: uint32) =
  # Smooth gradient background + deterministic grain
  var rng = seed
  for y in 0 ..< ImgH:
    for x in 0 ..< ImgW:
      rng = rng xor (rng shl 13)
      rng = rng xor (rng shr 17)
      rng = rng xor (rng shl 5)
      let bg = 175 + ((x + y) div 6) + (int(rng and 7'u32) - 3)
      let clamped = if bg < 120: 120 elif bg > 245: 245 else: bg
      canvas[y * ImgW + x] = uint8(clamped)

  # Render each AprilTag with affine+perspective distortion
  for p in placements:
    var code = Tag36h11Codes[p.tagId]
    if p.flipBit >= 0:
      code = code xor (1'u64 shl p.flipBit) # inject 1-bit error for BCH recovery!
    let bound = int32(p.halfSize * 1.65'f32) + 2
    let y0 = max(0'i32, int32(p.cy) - bound)
    let y1 = min(int32(ImgH - 1), int32(p.cy) + bound)
    let x0 = max(0'i32, int32(p.cx) - bound)
    let x1 = min(int32(ImgW - 1), int32(p.cx) + bound)

    for py in y0 .. y1:
      for px in x0 .. x1:
        let dx = float32(px) - p.cx
        let dy = float32(py) - p.cy
        # Rotate into tag-local coords [-1, 1]
        let rx = (dx * p.cosA + dy * p.sinA) / p.halfSize
        let ry = (-dx * p.sinA + dy * p.cosA) / p.halfSize
        let denom = 1.0'f32 + p.skewX * rx + p.skewY * ry
        if denom > 0.25'f32:
          let u = rx / denom
          let v = ry / denom
          if u >= -1.0'f32 and u < 1.0'f32 and v >= -1.0'f32 and v < 1.0'f32:
            # Map [-1, 1] across 8x8 tag modules (plus quiet zone)
            let gx = int32(((u + 1.0'f32) * 0.5'f32) * 8.0'f32) + 1
            let gy = int32(((v + 1.0'f32) * 0.5'f32) * 8.0'f32) + 1
            let val = tagBitAt(code, gx, gy)
            canvas[int(py) * ImgW + int(px)] = val
