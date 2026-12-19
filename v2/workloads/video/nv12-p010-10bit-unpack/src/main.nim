{.push checks: off.}
{.compile: "p010_simd.c".}

proc p010_unpack_shift_and_upsample_row(
  y_row: ptr uint16,
  uv_row0: ptr uint16,
  uv_row1: ptr uint16,
  y_norm_out: ptr float32,
  cb_norm_out: ptr float32,
  cr_norm_out: ptr float32,
  width: int32,
  y_is_odd: int32
) {.importc.}

proc bt2020_yuv_to_pq_rgb_f32_and_f16(
  y_norm: ptr float32,
  cb_norm: ptr float32,
  cr_norm: ptr float32,
  rgb_f32_out: ptr float32,
  rgb_f16_out: ptr uint16,
  count: int32
) {.importc.}

proc bulk_copy_u16(dst: ptr uint16, src: ptr uint16, count: int32) {.importc.}

const
  W = 128
  H = 96
  UV_W = W shr 1
  UV_H = H shr 1

var
  yPlane: array[W * H, uint16]
  uvPlane: array[UV_W * UV_H * 2, uint16]
  uvStaging: array[UV_W * UV_H * 2, uint16]
  yRowNorm: array[W, float32]
  cbRowNorm: array[W, float32]
  crRowNorm: array[W, float32]
  rgbF32: array[W * H * 3, float32]
  rgbF16: array[W * H * 3, uint16]

proc clamp10(v: int32, lo: int32, hi: int32): uint16 {.inline.} =
  var x = v
  if x < lo: x = lo
  if x > hi: x = hi
  result = uint16(x shl 6)

proc synthesizeP010Frame(frameSeed: uint32) =
  # Generate 10-bit limited-range HDR bars + smooth luma/chroma sweep packed as P010 (MSB-aligned)
  for y in 0..<H:
    for x in 0..<W:
      let bar = ((x * 8) div W) and 7
      let ramp = (y * 620) div H
      let wave = int32(((uint32(x * 7 + y * 5) + frameSeed * 17'u32) and 63'u32)) - 32
      let yVal = 120 + bar * 65 + ramp + wave
      yPlane[y * W + x] = clamp10(yVal, 64, 940)

  for cy in 0..<UV_H:
    for cx in 0..<UV_W:
      let bar = ((cx * 8) div UV_W) and 7
      let cbBase = 512 + ((bar and 1) * 2 - 1) * 180 + (cy - 24) * 5
      let crBase = 512 + (((bar shr 1) and 1) * 2 - 1) * 190 - (cx - 32) * 4
      let idx = (cy * UV_W + cx) * 2
      uvStaging[idx + 0] = clamp10(cbBase, 64, 960)
      uvStaging[idx + 1] = clamp10(crBase, 64, 960)

  # Exercise bulk-memory copy from staging buffer into active UV plane
  bulk_copy_u16(addr uvPlane[0], addr uvStaging[0], int32(UV_W * UV_H * 2))

proc fnv1a64(h: uint64, val: uint64): uint64 {.inline.} =
  result = (h xor val) * 1099511628211'u64

proc hashRowAndPeak(rowIdx: int32): (uint64, uint32) {.noinline.} =
  var h: uint64 = 14695981039346656037'u64
  var peakBits: uint32 = 0'u32
  let base = int(rowIdx) * W * 3
  for i in 0..<(W * 3):
    let f16 = rgbF16[base + i]
    let f32Bits = cast[uint32](rgbF32[base + i])
    h = fnv1a64(h, uint64(f16))
    h = fnv1a64(h, uint64(f32Bits and 0xfffffff0'u32))
    if f32Bits > peakBits:
      peakBits = f32Bits
  result = (h, peakBits)

proc benchmark*(): uint64 {.exportc.} =
  var acc: uint64 = 14695981039346656037'u64

  for frame in 0..<2:
    synthesizeP010Frame(uint32(frame))

    for y in 0..<H:
      let cy0 = y shr 1
      let cy1 = if cy0 + 1 < UV_H: cy0 + 1 else: cy0
      let yPtr = addr yPlane[y * W]
      let uv0Ptr = addr uvPlane[cy0 * UV_W * 2]
      let uv1Ptr = addr uvPlane[cy1 * UV_W * 2]

      p010_unpack_shift_and_upsample_row(
        yPtr,
        uv0Ptr,
        uv1Ptr,
        addr yRowNorm[0],
        addr cbRowNorm[0],
        addr crRowNorm[0],
        int32(W),
        int32(y and 1)
      )

      let dstBase = y * W * 3
      bt2020_yuv_to_pq_rgb_f32_and_f16(
        addr yRowNorm[0],
        addr cbRowNorm[0],
        addr crRowNorm[0],
        addr rgbF32[dstBase],
        addr rgbF16[dstBase],
        int32(W)
      )

    for y in 0..<H:
      let (rowHash, rowPeak) = hashRowAndPeak(int32(y))
      acc = fnv1a64(acc, rowHash)
      acc = fnv1a64(acc, uint64(rowPeak))

  result = acc
