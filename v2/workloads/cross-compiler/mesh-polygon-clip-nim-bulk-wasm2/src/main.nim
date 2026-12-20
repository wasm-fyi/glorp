proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var x_points: array[12, int32]
var y_points: array[12, int32]
var next_x: array[12, int32]
var next_y: array[12, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Clips survey mesh triangles to map tiles and accumulates conserved signed polygon area.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var tile: int32 = 0
  while (tile < 28):
    var triangle: int32 = 0
    while (triangle < 576):
      var i: int32 = 0
      while (i < 3):
        x_points[i] = (triangle * 173 + (triangle div 17) * i * 31 + tile * 13 + i * 137) mod 384
        y_points[i] = (triangle * 131 + (triangle div 19) * i * 17 + tile * 43 + i * 163) mod 384
        i = i + 1
      var count: int32 = 3
      var boundary: int32 = 0
      while (boundary < 4 and count > 0):
        var clips: int32 = 0
        var axis: int32 = boundary mod 2
        var cutoff: int32 = 64
        var direction: int32 = 1
        if (boundary > 1):
          cutoff = 320
          direction = -1
        i = 0
        while (i < count):
          var prior: int32 = (i + count - 1) mod count
          var a: int32 = x_points[prior]
          var b: int32 = x_points[i]
          var av: int32 = y_points[prior]
          var bv: int32 = y_points[i]
          if (axis == 1):
            a = y_points[prior]
            b = y_points[i]
            av = x_points[prior]
            bv = x_points[i]
          var low: int32 = (a - cutoff) * direction
          var high: int32 = (b - cutoff) * direction
          if ((low < 0 and high >= 0) or (low >= 0 and high < 0)):
            var other: int32 = av + (bv - av) * (cutoff - a) div (b - a)
            if (axis == 0):
              next_x[clips] = cutoff
              next_y[clips] = other
            else:
              next_x[clips] = other
              next_y[clips] = cutoff
            clips = clips + 1
          if (high >= 0):
            next_x[clips] = x_points[i]
            next_y[clips] = y_points[i]
            clips = clips + 1
          i = i + 1
        glorpBulkCopy(addr x_points[0], addr next_x[0], csize_t(clips * 4))
        glorpBulkCopy(addr y_points[0], addr next_y[0], csize_t(clips * 4))
        i = clips
        count = clips
        boundary = boundary + 1
      var signed_area: int32 = 0
      i = 0
      while (i < count):
        var next_point: int32 = (i + 1) mod count
        signed_area = signed_area + x_points[i] * y_points[next_point] - x_points[next_point] * y_points[i]
        i = i + 1
      if (signed_area < 0):
        signed_area = 0 - signed_area
      digest = mix(digest, count)
      digest = mix(digest, signed_area)
      triangle = triangle + 1
    tile = tile + 1
  return digest
