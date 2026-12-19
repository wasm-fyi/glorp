import rabitq_types

var
  gSign1*: array[DIM, float32]
  gSign2*: array[DIM, float32]
  gSign3*: array[DIM, float32]

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc initRotation*(seed: uint64) =
  var s = seed
  for i in 0 ..< DIM:
    let r = splitmix64(s)
    gSign1[i] = if (r and 1'u64) != 0'u64: 1.0'f32 else: -1.0'f32
    gSign2[i] = if (r and 2'u64) != 0'u64: 1.0'f32 else: -1.0'f32
    gSign3[i] = if (r and 4'u64) != 0'u64: 1.0'f32 else: -1.0'f32

proc fwht128(v: var array[DIM, float32]) {.inline.} =
  var h = 1
  while h < DIM:
    var i = 0
    while i < DIM:
      for j in i ..< (i + h):
        let x = v[j]
        let y = v[j + h]
        v[j] = x + y
        v[j + h] = x - y
      i += h * 2
    h = h * 2
  # Normalize by 1 / sqrt(128) = 0.08838834764831844
  const invSqrt128 = 0.08838834764831844'f32
  for i in 0 ..< DIM:
    v[i] = v[i] * invSqrt128

proc applyOrthogonalRotation*(src: ptr float32, dst: var array[DIM, float32]) =
  let s = cast[ptr UncheckedArray[float32]](src)
  for i in 0 ..< DIM:
    dst[i] = s[i] * gSign1[i]
  fwht128(dst)
  for i in 0 ..< DIM:
    dst[i] = dst[i] * gSign2[i]
  fwht128(dst)
  for i in 0 ..< DIM:
    dst[i] = dst[i] * gSign3[i]
