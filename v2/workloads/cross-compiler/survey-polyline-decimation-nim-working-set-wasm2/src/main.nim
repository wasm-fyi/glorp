proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var coordinates_y: array[512, int32]
var selected: array[512, int32]
var stack_left: array[512, int32]
var stack_right: array[512, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Simplifies dense survey tracks by recursive splitting with an L1-scaled point-to-line error bound.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var survey: int32 = 0
  while (survey < 42):
    glorpBulkFill(addr selected[0], 0, csize_t(512 * 4))
    var point: int32 = 0
    while (point < 512):
      var phase: int32 = (point * (3 + survey mod 5)) mod 190
      if (phase >= 95):
        phase = 190 - phase
      coordinates_y[point] = phase * (2 + (point div 113) mod 3) + (point * 19 + survey * 23) mod 27
      point = point + 1
    selected[0] = 1
    selected[511] = 1
    stack_left[0] = 0
    stack_right[0] = 511
    var depth: int32 = 1
    var tolerance: int32 = 4 + survey mod 14
    while (depth > 0):
      depth = depth - 1
      var left: int32 = stack_left[depth]
      var right: int32 = stack_right[depth]
      var dy: int32 = coordinates_y[right] - coordinates_y[left]
      var dx: int32 = right - left
      var scale: int32 = dx + dy
      if (dy < 0):
        scale = dx - dy
      var furthest: int32 = 0
      var error_value: int32 = scale * tolerance
      point = left + 1
      while (point < right):
        var vertical: int32 = coordinates_y[point] - coordinates_y[left]
        var cross: int32 = vertical * dx - (point - left) * dy
        if (cross < 0):
          cross = 0 - cross
        if (cross > error_value):
          error_value = cross
          furthest = point
        point = point + 1
      if (furthest > 0):
        selected[furthest] = 1
        stack_left[depth] = left
        stack_right[depth] = furthest
        stack_left[depth + 1] = furthest
        stack_right[depth + 1] = right
        depth = depth + 2
    point = 0
    while (point < 512):
      if (selected[point] == 1):
        digest = mix(digest, point)
        digest = mix(digest, coordinates_y[point])
      point = point + 1
    survey = survey + 1
  return digest
