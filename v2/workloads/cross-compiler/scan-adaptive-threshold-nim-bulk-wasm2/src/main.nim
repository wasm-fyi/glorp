proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var summed: array[6305, int32]
var squared: array[6305, int32]
var sampled: array[6144, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Binarizes unevenly illuminated document scans using integral sums, local variances and row run lengths.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var scan_id: int32 = 0
  while (scan_id < 32):
    glorpBulkFill(addr summed[0], 0, csize_t(97 * 4))
    glorpBulkFill(addr squared[0], 0, csize_t(97 * 4))
    var x: int32 = 97
    var y: int32 = 0
    while (y < 64):
      var row_sum: int32 = 0
      var row_square: int32 = 0
      summed[(y + 1) * 97] = 0
      squared[(y + 1) * 97] = 0
      x = 0
      while (x < 96):
        var pixel: int32 = 126 + (x * 13 + 19 * (y div 11) + 7 * scan_id) mod 113
        if ((x + y * 7 + (scan_id div 2) * 13) mod 31 < 8):
          pixel = pixel div 3 + (x * y) mod 19
        sampled[y * 96 + x] = pixel
        row_sum = row_sum + pixel
        row_square = row_square + pixel * pixel
        summed[(y + 1) * 97 + x + 1] = row_sum + summed[y * 97 + x + 1]
        squared[(y + 1) * 97 + x + 1] = row_square + squared[y * 97 + x + 1]
        x = x + 1
      y = y + 1
    y = 0
    while (y < 64):
      x = 0
      var run: int32 = 0
      while (x < 96):
        var left: int32 = 0
        var right: int32 = 96
        var top: int32 = 0
        var bottom: int32 = 64
        if (x >= 5):
          left = x - 5
        if (x < 90):
          right = x + 6
        if (y >= 4):
          top = y - 4
        if (y < 59):
          bottom = y + 5
        var area: int32 = (right - left) * (bottom - top)
        var ul: int32 = top * 97 + left
        var ur: int32 = top * 97 + right
        var ll: int32 = bottom * 97 + left
        var lr: int32 = bottom * 97 + right
        var local_sum: int32 = summed[lr] + summed[ul] - summed[ur] - summed[ll]
        var local_square: int32 = squared[lr] + squared[ul] - squared[ur] - squared[ll]
        var avg: int32 = local_sum div area
        var spread: int32 = local_square div area - avg * avg
        var cut: int32 = avg - 9
        if (spread > 2600):
          cut = avg - 18
        if (sampled[y * 96 + x] < cut):
          run = run + 1
        elif (run > 0):
          digest = mix(digest, (x - run) * 128 + run)
          run = 0
        x = x + 1
      if (run > 0):
        digest = mix(digest, (96 - run) * 128 + run)
      digest = mix(digest, 16384 + y)
      y = y + 1
    scan_id = scan_id + 1
  return digest
