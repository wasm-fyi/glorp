import types

proc ssim_downsample2x_simd*(src: ptr float32; dst: ptr float32; src_w, src_h: int32) {.importc, cdecl.}
proc ssim_copy_plane_bulk*(dst: ptr float32; src: ptr float32; count: int32) {.importc, cdecl.}

proc buildPyramid*(pyr: var PyramidBuffers; basePlane: ptr float32; baseW, baseH: int32) =
  var off = 0'i32
  var w = baseW
  var h = baseH

  pyr.offsets[0] = 0'i32
  pyr.widths[0] = w
  pyr.heights[0] = h
  ssim_copy_plane_bulk(addr pyr.data[0], basePlane, w * h)

  for s in 1 ..< NumScales:
    let prevOff = pyr.offsets[s - 1]
    let prevW = pyr.widths[s - 1]
    let prevH = pyr.heights[s - 1]
    off += prevW * prevH
    w = prevW shr 1
    h = prevH shr 1
    pyr.offsets[s] = off
    pyr.widths[s] = w
    pyr.heights[s] = h
    ssim_downsample2x_simd(addr pyr.data[prevOff], addr pyr.data[off], prevW, prevH)
