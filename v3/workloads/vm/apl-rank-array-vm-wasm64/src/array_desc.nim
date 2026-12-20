const
  MAX_RANK* = 4
  F64_SLAB_CAP* = 16384
  I32_SLAB_CAP* = 16384

type
  DType* = enum
    dtF64 = 0
    dtI32 = 1

  ArrayDesc* = object
    rank*:     int32
    shape*:    array[MAX_RANK, int32]
    strides*:  array[MAX_RANK, int32]
    totalLen*: int32
    dtype*:    DType
    dataOff*:  int32

var
  gF64Slab*: array[F64_SLAB_CAP, float64]
  gI32Slab*: array[I32_SLAB_CAP, int32]
  gF64Top*: int32 = 0
  gI32Top*: int32 = 0

{.push header: "apl_simd.h".}
proc apl_bulk_copy*(dst: pointer; src: pointer; bytes: int32) {.importc.}
proc apl_iota_i32_simd*(dst: ptr int32; n, start: int32) {.importc.}
proc apl_iota_f64_simd*(dst: ptr float64; n: int32; start: float64) {.importc.}
proc apl_binop_i32_simd*(op: int32; a, b, dst: ptr int32; n: int32) {.importc.}
proc apl_binop_f64_simd*(op: int32; a, b, dst: ptr float64; n: int32) {.importc.}
proc apl_fold_i32_simd*(op: int32; src: ptr int32; n: int32): int32 {.importc.}
proc apl_fold_f64_simd*(op: int32; src: ptr float64; n: int32): float64 {.importc.}
proc apl_scan_f64_simd*(op: int32; src, dst: ptr float64; n: int32) {.importc.}
proc apl_scan_i32_simd*(op: int32; src, dst: ptr int32; n: int32) {.importc.}
proc apl_matmul_f64_simd*(a, b, c: ptr float64; m, k, n: int32) {.importc.}
{.pop.}

proc resetSlabs*() =
  gF64Top = 0
  gI32Top = 0

proc allocF64*(n: int32): int32 =
  let off = gF64Top
  if off + n > F64_SLAB_CAP: return -1'i32
  gF64Top = off + n
  return off

proc allocI32*(n: int32): int32 =
  let off = gI32Top
  if off + n > I32_SLAB_CAP: return -1'i32
  gI32Top = off + n
  return off

proc computeRowMajorStrides*(desc: var ArrayDesc) =
  var stride = 1'i32
  var total = 1'i32
  var ax = desc.rank - 1
  while ax >= 0:
    desc.strides[ax] = stride
    stride *= desc.shape[ax]
    total *= desc.shape[ax]
    dec ax
  desc.totalLen = total

proc isContiguous*(desc: ptr ArrayDesc): bool =
  var expected = 1'i32
  var ax = desc.rank - 1
  while ax >= 0:
    if desc.shape[ax] > 1 and desc.strides[ax] != expected:
      return false
    expected *= desc.shape[ax]
    dec ax
  return true

proc linearToOffset*(desc: ptr ArrayDesc; linIdx: int32): int32 =
  var rem = linIdx
  var off = 0'i32
  var ax = desc.rank - 1
  while ax >= 0:
    let dim = desc.shape[ax]
    let coord = rem mod dim
    rem = rem div dim
    off += coord * desc.strides[ax]
    dec ax
  return desc.dataOff + off

proc makeContiguous*(src: ptr ArrayDesc; dst: var ArrayDesc): bool =
  dst.rank = src.rank
  dst.dtype = src.dtype
  for i in 0 ..< MAX_RANK:
    dst.shape[i] = src.shape[i]
    dst.strides[i] = 0
  computeRowMajorStrides(dst)

  if src.dtype == dtF64:
    let off = allocF64(dst.totalLen)
    if off < 0: return false
    dst.dataOff = off
    if isContiguous(src):
      apl_bulk_copy(addr gF64Slab[off], addr gF64Slab[src.dataOff], dst.totalLen * 8)
    else:
      for i in 0 ..< dst.totalLen:
        gF64Slab[off + i] = gF64Slab[linearToOffset(src, i)]
  else:
    let off = allocI32(dst.totalLen)
    if off < 0: return false
    dst.dataOff = off
    if isContiguous(src):
      apl_bulk_copy(addr gI32Slab[off], addr gI32Slab[src.dataOff], dst.totalLen * 4)
    else:
      for i in 0 ..< dst.totalLen:
        gI32Slab[off + i] = gI32Slab[linearToOffset(src, i)]
  return true

proc transposeArray*(src: ptr ArrayDesc): ArrayDesc =
  var res = src[]
  if src.rank <= 1:
    return res
  for ax in 0 ..< src.rank:
    res.shape[ax] = src.shape[src.rank - 1 - ax]
    res.strides[ax] = src.strides[src.rank - 1 - ax]
  return res
