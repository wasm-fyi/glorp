{.push checks: off.}

var change_head: array[257, int32]
var event_next: array[1025, int32]
var event_lower: array[1025, int32]
var event_upper: array[1025, int32]
var coverage_units: array[192, int32]
var previous_mask: array[192, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Sweeps geofence rectangles to compute union area and boundary length over a raster coordinate domain.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var zone: int32 = 0
  while (zone < 30):
    var x: int32 = 0
    while (x <= 256):
      change_head[x] = 0
      x = x + 1
    zeroMem(addr coverage_units[0], sizeof(coverage_units))
    zeroMem(addr previous_mask[0], sizeof(previous_mask))
    var y: int32 = 192
    var item: int32 = 0
    while (item < 512):
      var left: int32 = (item * 73 + (item div 17) * 47 + zone * 37) mod 256
      var lower: int32 = (item * 31 + (item div 19) * 13 + zone * 71) mod 192
      var right: int32 = left + 1 + (item * 19 + zone * 17) mod 27
      var upper: int32 = lower + 1 + (item * 83 + zone * 41) mod 19
      if (right > 256):
        right = 256
      if (upper > 192):
        upper = 192
      var opening: int32 = item * 2 + 1
      var closing: int32 = opening + 1
      event_next[opening] = change_head[left]
      event_lower[opening] = lower
      event_upper[opening] = upper
      change_head[left] = opening
      event_next[closing] = change_head[right]
      event_lower[closing] = lower
      event_upper[closing] = upper
      change_head[right] = closing
      item = item + 1
    var area: int32 = 0
    var perimeter: int32 = 0
    x = 0
    while (x <= 256):
      var event_id: int32 = change_head[x]
      while (event_id > 0):
        y = event_lower[event_id]
        var upper: int32 = event_upper[event_id]
        var direction: int32 = 1
        if (event_id mod 2 == 0):
          direction = -1
        while (y < upper):
          coverage_units[y] = coverage_units[y] + direction
          y = y + 1
        event_id = event_next[event_id]
      y = 0
      var below: int32 = 0
      while (y < 192):
        var state: int32 = 0
        if (coverage_units[y] > 0):
          state = 1
        if (state != below):
          perimeter = perimeter + 1
        if (state != previous_mask[y]):
          perimeter = perimeter + 1
        previous_mask[y] = state
        below = state
        area = area + state
        y = y + 1
      perimeter = perimeter + below
      x = x + 1
    digest = mix(digest, area)
    digest = mix(digest, perimeter)
    zone = zone + 1
  return digest
