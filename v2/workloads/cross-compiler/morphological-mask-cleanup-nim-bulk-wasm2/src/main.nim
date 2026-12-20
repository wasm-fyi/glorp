proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var coverage_mask: array[4096, int32]
var pending_mask: array[4096, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Removes speckle and bridges small gaps in binary coverage masks with alternating cross stencils.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var frame: int32 = 0
  while (frame < 25):
    var pixel: int32 = 0
    while (pixel < 4096):
      var x: int32 = pixel mod 64
      var y: int32 = pixel div 64
      var footprint: int32 = ((x div 9) * (y div 7) + frame * (y div 11) + x * 3 + y * 5) mod 47
      var assigned: int32 = 0
      if (footprint < 18 or ((x + y + frame) mod 16 < 10 and (x + 3 * y + frame) mod 37 < 25)):
        assigned = 1
      if ((x * 13 + y * 19 + frame * 17) mod 61 < 4):
        assigned = 1 - assigned
      coverage_mask[pixel] = assigned
      pixel = pixel + 1
    var phase: int32 = 0
    while (phase < 4):
      pixel = 0
      while (pixel < 4096):
        var count: int32 = coverage_mask[pixel]
        if (pixel mod 64 > 0):
          count = count + coverage_mask[pixel - 1]
        if (pixel mod 64 < 63):
          count = count + coverage_mask[pixel + 1]
        if (pixel >= 64):
          count = count + coverage_mask[pixel - 64]
        if (pixel < 4032):
          count = count + coverage_mask[pixel + 64]
        var assigned: int32 = 0
        if (phase == 0 or phase == 3):
          if (count == 5):
            assigned = 1
        else:
          if (count > 0):
            assigned = 1
        pending_mask[pixel] = assigned
        pixel = pixel + 1
      glorpBulkCopy(addr coverage_mask[0], addr pending_mask[0], csize_t(4096 * 4))
      pixel = 4096
      phase = phase + 1
    var y: int32 = 0
    while (y < 64):
      var x: int32 = 0
      var runs: int32 = 0
      var prev: int32 = 0
      var pixels: int32 = 0
      while (x < 64):
        var value: int32 = coverage_mask[y * 64 + x]
        if (value > prev):
          runs = runs + 1
        pixels = pixels + value
        prev = value
        x = x + 1
      digest = mix(digest, 65 * runs + pixels)
      y = y + 1
    frame = frame + 1
  return digest
