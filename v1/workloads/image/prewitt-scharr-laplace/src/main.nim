import edge

proc glorp_heap_reset() {.importc.}

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc generateTestImage(): seq[uint8] =
  result = newSeq[uint8](IMG_N)
  for y in 0 ..< IMG_H:
    for x in 0 ..< IMG_W:
      var val = 24 + ((x + y) shr 2)
      # Tilted ellipse
      let dx = x - 48
      let dy = y - 48
      let r2 = dx * dx + dy * dy
      if r2 <= 784:
        val = 210 - (r2 shr 4)
      # Sharp rectangle inset
      if x >= 14 and x < 38 and y >= 14 and y < 38:
        val = 240
      # High-frequency diagonal stripes in bottom-right
      if x >= 58 and y >= 58:
        if ((x - y) and 7) < 4:
          val = 195
        else:
          val = 45
      result[y * IMG_W + x] = uint8(clamp(val, 0, 255))

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  let img = generateTestImage()
  var maps: EdgeMaps
  computePrewittAndScharr(img, maps)
  computeGaussianAndLoG(img, maps)

  var h = 14695981039346656037'u64
  var edgeCount = 0'u64
  for i in 0 ..< IMG_N:
    h = fnv64(h, uint64(uint16(maps.prewittGx[i])) or (uint64(uint16(maps.prewittGy[i])) shl 16))
    h = fnv64(h, uint64(uint16(maps.scharrGx[i])) or (uint64(uint16(maps.scharrGy[i])) shl 16))
    h = fnv64(h, uint64(maps.scharrMag[i]))
    h = fnv64(h, uint64(uint16(maps.logResp[i])))
    if maps.zeroCross[i] > 0'u8:
      edgeCount += 1'u64
      h = fnv64(h, uint64(maps.zeroCross[i]))
  h = fnv64(h, edgeCount)
  h
