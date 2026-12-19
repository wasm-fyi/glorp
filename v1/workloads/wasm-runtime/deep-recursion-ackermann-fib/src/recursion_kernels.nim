type
  Frame12* = object
    a0*, a1*, a2*, a3*: uint64
    a4*, a5*, a6*, a7*: uint64
    a8*, a9*, a10*, a11*: uint64

proc fnv64*(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc ackermann*(m, n: uint32): uint32 {.noinline.} =
  if m == 0'u32:
    return n + 1'u32
  elif n == 0'u32:
    return ackermann(m - 1'u32, 1'u32)
  else:
    let inner = ackermann(m, n - 1'u32)
    return ackermann(m - 1'u32, inner)

proc mccarthy91*(n: int32): int32 {.noinline.} =
  if n > 100:
    return n - 10
  else:
    let r = mccarthy91(n + 11)
    return mccarthy91(r)

proc tak*(x, y, z: int32): int32 {.noinline.} =
  if y < x:
    let a = tak(x - 1, y, z)
    let b = tak(y - 1, z, x)
    let c = tak(z - 1, x, y)
    return tak(a, b, c)
  else:
    return z

proc hofFemale*(n: uint32): uint32 {.noinline.}
proc hofMale*(n: uint32): uint32 {.noinline.}

proc hofFemale*(n: uint32): uint32 =
  if n == 0'u32:
    return 1'u32
  return n - hofMale(hofFemale(n - 1'u32))

proc hofMale*(n: uint32): uint32 =
  if n == 0'u32:
    return 0'u32
  return n - hofFemale(hofMale(n - 1'u32))

proc recFibSplit*(n: uint32, salt: uint64): uint64 {.noinline.} =
  if n <= 1'u32:
    return uint64(n) xor (salt and 0xFF'u64)
  let a = recFibSplit(n - 1'u32, salt + 1'u64)
  let b = recFibSplit(n - 2'u32, salt + 3'u64)
  return (a + b) xor ((salt * 2654435761'u64) and 0xFFFF'u64)

proc ping12*(
  depth: uint32,
  p0, p1, p2, p3, p4, p5, p6, p7, p8, p9, p10, p11: uint64,
  frameOut: ptr Frame12
): uint64 {.noinline.}

proc pong12*(
  depth: uint32,
  p0, p1, p2, p3, p4, p5, p6, p7, p8, p9, p10, p11: uint64,
  frameOut: ptr Frame12
): uint64 {.noinline.}

proc ping12*(
  depth: uint32,
  p0, p1, p2, p3, p4, p5, p6, p7, p8, p9, p10, p11: uint64,
  frameOut: ptr Frame12
): uint64 =
  var localFrame: Frame12
  localFrame.a0 = p0 xor p11
  localFrame.a1 = p1 + p10
  localFrame.a2 = p2 xor (p9 shr 3)
  localFrame.a3 = p3 + (p8 shl 1)
  localFrame.a4 = p4 xor p0
  localFrame.a5 = p5 + p1
  localFrame.a6 = p6 xor p2
  localFrame.a7 = p7 + p3
  localFrame.a8 = p8 xor p4
  localFrame.a9 = p9 + p5
  localFrame.a10 = p10 xor p6
  localFrame.a11 = p11 + p7

  if depth == 0'u32:
    frameOut[] = localFrame
    return localFrame.a0 xor localFrame.a5 xor localFrame.a11

  var subFrame: Frame12
  let child = pong12(
    depth - 1'u32,
    localFrame.a1, localFrame.a2, localFrame.a3, localFrame.a4,
    localFrame.a5, localFrame.a6, localFrame.a7, localFrame.a8,
    localFrame.a9, localFrame.a10, localFrame.a11, localFrame.a0 + uint64(depth),
    addr subFrame
  )
  let post = fnv64(child, subFrame.a3 xor subFrame.a9)
  frameOut[] = localFrame
  return post + (localFrame.a2 xor localFrame.a7)

proc pong12*(
  depth: uint32,
  p0, p1, p2, p3, p4, p5, p6, p7, p8, p9, p10, p11: uint64,
  frameOut: ptr Frame12
): uint64 =
  var localFrame: Frame12
  localFrame.a0 = p0 + 0x9e3779b97f4a7c15'u64
  localFrame.a1 = p1 xor p0
  localFrame.a2 = p2 + p1
  localFrame.a3 = p3 xor p2
  localFrame.a4 = p4 + p3
  localFrame.a5 = p5 xor p4
  localFrame.a6 = p6 + p5
  localFrame.a7 = p7 xor p6
  localFrame.a8 = p8 + p7
  localFrame.a9 = p9 xor p8
  localFrame.a10 = p10 + p9
  localFrame.a11 = p11 xor p10

  if depth == 0'u32:
    frameOut[] = localFrame
    return localFrame.a1 + localFrame.a6 + localFrame.a10

  var subFrame: Frame12
  let child = ping12(
    depth - 1'u32,
    localFrame.a11, localFrame.a0, localFrame.a1, localFrame.a2,
    localFrame.a3, localFrame.a4, localFrame.a5, localFrame.a6,
    localFrame.a7, localFrame.a8, localFrame.a9, localFrame.a10 xor uint64(depth),
    addr subFrame
  )
  let post = fnv64(child, subFrame.a0 + subFrame.a6)
  frameOut[] = localFrame
  return post xor (localFrame.a4 + localFrame.a8)
