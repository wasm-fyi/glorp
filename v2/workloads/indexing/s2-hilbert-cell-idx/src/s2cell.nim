{.push checks: off.}

proc c_sin*(x: float64): float64 {.importc: "sin", header: "<math.h>".}
proc c_cos*(x: float64): float64 {.importc: "cos", header: "<math.h>".}
proc c_sqrt*(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}
proc c_floor*(x: float64): float64 {.importc: "floor", header: "<math.h>".}
proc c_fabs*(x: float64): float64 {.importc: "fabs", header: "<math.h>".}
proc c_atan2*(y, x: float64): float64 {.importc: "atan2", header: "<math.h>".}

const
  KMaxLevel* = 30
  KPosBits* = 2 * KMaxLevel + 1 # 61
  KMaxSize* = 1'i32 shl KMaxLevel
  KSwapMask* = 0x01'u32
  KInvertMask* = 0x02'u32

  # Hilbert lookup tables: posToIJ[orientation][pos] = (i<<1 | j)
  KPosToIJ*: array[4, array[4, int32]] = [
    [0'i32, 1'i32, 3'i32, 2'i32],
    [0'i32, 2'i32, 3'i32, 1'i32],
    [3'i32, 2'i32, 0'i32, 1'i32],
    [3'i32, 1'i32, 0'i32, 2'i32],
  ]

  KPosToOrientation*: array[4, int32] = [1'i32, 0'i32, 0'i32, 3'i32]

type
  S2Point* = object
    x*, y*, z*: float64

  S2CellId* = distinct uint64

func `==`*(a, b: S2CellId): bool {.borrow.}
func `<`*(a, b: S2CellId): bool {.borrow.}
func `<=`*(a, b: S2CellId): bool {.borrow.}

proc dot*(a, b: S2Point): float64 {.inline.} =
  a.x * b.x + a.y * b.y + a.z * b.z

proc cross*(a, b: S2Point): S2Point {.inline.} =
  S2Point(
    x: a.y * b.z - a.z * b.y,
    y: a.z * b.x - a.x * b.z,
    z: a.x * b.y - a.y * b.x
  )

proc norm2*(a: S2Point): float64 {.inline.} =
  a.x * a.x + a.y * a.y + a.z * a.z

proc normalize*(a: S2Point): S2Point =
  let n = c_sqrt(norm2(a))
  if n == 0.0:
    return S2Point(x: 1.0, y: 0.0, z: 0.0)
  let inv = 1.0 / n
  S2Point(x: a.x * inv, y: a.y * inv, z: a.z * inv)

proc chordDist2*(a, b: S2Point): float64 {.inline.} =
  let dx = a.x - b.x
  let dy = a.y - b.y
  let dz = a.z - b.z
  dx * dx + dy * dy + dz * dz

proc fromLatLonDeg*(latDeg, lonDeg: float64): S2Point =
  const degToRad = 3.14159265358979323846 / 180.0
  let phi = latDeg * degToRad
  let theta = lonDeg * degToRad
  let cphi = c_cos(phi)
  S2Point(x: c_cos(theta) * cphi, y: c_sin(theta) * cphi, z: c_sin(phi))

proc faceUVToXYZ*(face: int32, u, v: float64): S2Point =
  case face
  of 0: S2Point(x: 1.0, y: u, z: v)
  of 1: S2Point(x: -u, y: 1.0, z: v)
  of 2: S2Point(x: -u, y: -v, z: 1.0)
  of 3: S2Point(x: -1.0, y: -v, z: -u)
  of 4: S2Point(x: v, y: -1.0, z: -u)
  else: S2Point(x: v, y: u, z: -1.0)

proc getFace*(p: S2Point): int32 =
  let ax = c_fabs(p.x)
  let ay = c_fabs(p.y)
  let az = c_fabs(p.z)
  if ax > ay:
    if ax > az:
      return if p.x < 0.0: 3'i32 else: 0'i32
    else:
      return if p.z < 0.0: 5'i32 else: 2'i32
  else:
    if ay > az:
      return if p.y < 0.0: 4'i32 else: 1'i32
    else:
      return if p.z < 0.0: 5'i32 else: 2'i32

proc xyzToFaceUV*(p: S2Point): tuple[face: int32, u, v: float64] =
  let face = getFace(p)
  case face
  of 0: (face, p.y / p.x, p.z / p.x)
  of 1: (face, -p.x / p.y, p.z / p.y)
  of 2: (face, -p.x / p.z, -p.y / p.z)
  of 3: (face, p.z / p.x, p.y / p.x)
  of 4: (face, p.z / p.y, -p.x / p.y)
  else: (face, -p.y / p.z, -p.x / p.z)

proc uvToST*(u: float64): float64 {.inline.} =
  if u >= 0.0:
    0.5 * c_sqrt(1.0 + 3.0 * u)
  else:
    1.0 - 0.5 * c_sqrt(1.0 - 3.0 * u)

proc stToUV*(s: float64): float64 {.inline.} =
  if s >= 0.5:
    (1.0 / 3.0) * (4.0 * s * s - 1.0)
  else:
    (1.0 / 3.0) * (1.0 - 4.0 * (1.0 - s) * (1.0 - s))

proc stToIJ*(s: float64): int32 {.inline.} =
  var v = int32(c_floor(float64(KMaxSize) * s))
  if v < 0: v = 0
  elif v >= KMaxSize: v = KMaxSize - 1
  v

proc ijToSTMin*(i: int32): float64 {.inline.} =
  float64(i) / float64(KMaxSize)

proc fromFaceIJ*(face, i, j: int32): S2CellId =
  var n = uint64(face) shl KPosBits
  var bits = face and 1
  # Process 30 levels from MSB (level 1, bit 29) down to LSB (level 30, bit 0)
  for k in countdown(29'i32, 0'i32):
    let ib = (i shr k) and 1
    let jb = (j shr k) and 1
    let ij = (ib shl 1) or jb
    var pos = 0'i32
    for p in 0'i32 ..< 4'i32:
      if KPosToIJ[bits][p] == ij:
        pos = p
        break
    n = n or (uint64(pos) shl (2 * k + 1))
    bits = bits xor KPosToOrientation[pos]
  n = n or 1'u64
  S2CellId(n)

proc fromPoint*(p: S2Point): S2CellId =
  let (face, u, v) = xyzToFaceUV(p)
  let i = stToIJ(uvToST(u))
  let j = stToIJ(uvToST(v))
  fromFaceIJ(face, i, j)

proc fromFace*(face: int32): S2CellId {.inline.} =
  S2CellId((uint64(face) shl KPosBits) or (1'u64 shl (KPosBits - 1)))

proc lsb*(id: S2CellId): uint64 {.inline.} =
  let x = uint64(id)
  x and (0'u64 - x)

proc level*(id: S2CellId): int32 =
  var l = uint64(id)
  l = l and (0'u64 - l)
  # Count trailing zeros / 2 -> 30 - tz/2
  var tz = 0'i32
  while (l and 1'u64) == 0'u64 and tz < 62:
    l = l shr 1
    tz += 1
  KMaxLevel - (tz shr 1)

proc face*(id: S2CellId): int32 {.inline.} =
  int32(uint64(id) shr KPosBits)

proc parent*(id: S2CellId, lvl: int32): S2CellId {.inline.} =
  let newLsb = 1'u64 shl (2 * (KMaxLevel - lvl))
  let x = (uint64(id) and (not (newLsb - 1'u64))) or newLsb
  S2CellId(x)

proc child*(id: S2CellId, pos: int32): S2CellId {.inline.} =
  let newLsb = lsb(id) shr 2
  S2CellId(uint64(id) + (uint64(2 * pos + 1) - 4'u64) * newLsb)

proc rangeMin*(id: S2CellId): S2CellId {.inline.} =
  S2CellId(uint64(id) - (lsb(id) - 1'u64))

proc rangeMax*(id: S2CellId): S2CellId {.inline.} =
  S2CellId(uint64(id) + (lsb(id) - 1'u64))

proc contains*(a, b: S2CellId): bool {.inline.} =
  b >= a.rangeMin() and b <= a.rangeMax()

proc intersects*(a, b: S2CellId): bool {.inline.} =
  b.rangeMin() <= a.rangeMax() and b.rangeMax() >= a.rangeMin()

proc toFaceIJOrientation*(id: S2CellId): tuple[face, i, j, orientation: int32] =
  let f = id.face()
  var bits = f and 1
  var i = 0'i32
  var j = 0'i32
  let lvl = id.level()
  for k in countdown(29'i32, 30'i32 - lvl):
    let pos = int32((uint64(id) shr (2 * k + 1)) and 3'u64)
    let ij = KPosToIJ[bits][pos]
    i = i or (((ij shr 1) and 1) shl k)
    j = j or ((ij and 1) shl k)
    bits = bits xor KPosToOrientation[pos]
  # Center offset for non-leaf cells
  if lvl < KMaxLevel:
    let delta = 1'i32 shl (KMaxLevel - lvl - 1)
    i = i or delta
    j = j or delta
  (f, i, j, bits)

proc toPoint*(id: S2CellId): S2Point =
  let (f, i, j, _) = toFaceIJOrientation(id)
  let s = (float64(i) + 0.5) / float64(KMaxSize)
  let t = (float64(j) + 0.5) / float64(KMaxSize)
  normalize(faceUVToXYZ(f, stToUV(s), stToUV(t)))

proc getBoundUV*(id: S2CellId): tuple[face: int32, u0, v0, u1, v1: float64] =
  let f = id.face()
  let lvl = id.level()
  var bits = f and 1
  var i = 0'i32
  var j = 0'i32
  for k in countdown(29'i32, 30'i32 - lvl):
    let pos = int32((uint64(id) shr (2 * k + 1)) and 3'u64)
    let ij = KPosToIJ[bits][pos]
    i = i or (((ij shr 1) and 1) shl k)
    j = j or ((ij and 1) shl k)
    bits = bits xor KPosToOrientation[pos]
  let size = 1'i32 shl (KMaxLevel - lvl)
  let u0 = stToUV(ijToSTMin(i))
  let v0 = stToUV(ijToSTMin(j))
  let u1 = stToUV(ijToSTMin(i + size))
  let v1 = stToUV(ijToSTMin(j + size))
  (f, u0, v0, u1, v1)

proc getVertices*(id: S2CellId): array[4, S2Point] =
  let (f, u0, v0, u1, v1) = getBoundUV(id)
  [
    normalize(faceUVToXYZ(f, u0, v0)),
    normalize(faceUVToXYZ(f, u1, v0)),
    normalize(faceUVToXYZ(f, u1, v1)),
    normalize(faceUVToXYZ(f, u0, v1)),
  ]
