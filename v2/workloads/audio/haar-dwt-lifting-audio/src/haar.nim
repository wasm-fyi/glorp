{.push checks: off.}

{.compile: "haar_simd.c".}

proc haar_unpack_i16_to_i32*(src: ptr int16, dst: ptr int32, count: cint) {.importc.}
proc haar_lift_fwd_level*(buf: ptr int32, scratch_odd: ptr int32, half_n: cint) {.importc.}
proc haar_lift_inv_level*(buf: ptr int32, scratch_odd: ptr int32, half_n: cint) {.importc.}

const
  BLOCK_LEN* = 1024
  DWT_LEVELS* = 5

proc forwardHaarDwt*(buf: ptr int32, scratch: ptr int32, n: int, levels: int) =
  var cur = n
  for lvl in 0..<levels:
    if cur < 2:
      break
    haar_lift_fwd_level(buf, scratch, cint(cur shr 1))
    cur = cur shr 1

proc inverseHaarDwt*(buf: ptr int32, scratch: ptr int32, n: int, levels: int) =
  var cur = n shr levels
  if cur < 1:
    cur = 1
  for lvl in 0..<levels:
    haar_lift_inv_level(buf, scratch, cint(cur))
    cur = cur shl 1

proc deadzoneQuantizeDetail*(buf: var openArray[int32], n: int, levels: int, thresh: int32): int32 =
  ## Soft-threshold / deadzone quantize high-frequency detail bands and count nonzeros.
  let approxEnd = n shr levels
  var nonzeros: int32 = 0
  for i in approxEnd..<n:
    let v = buf[i]
    let av = if v < 0: -v else: v
    if av < thresh:
      buf[i] = 0
    else:
      nonzeros += 1
  return nonzeros
