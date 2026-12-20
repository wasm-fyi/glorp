proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var coordinates_x: array[88, int32]
var coordinates_y: array[88, int32]
var distance_map: array[7744, int32]
var order_ids: array[88, int32]
var picked: array[88, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Builds warehouse picking tours using nearest-neighbor seeding and bounded first-improvement two-opt.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var wave: int32 = 0
  while (wave < 18):
    glorpBulkFill(addr picked[0], 0, csize_t(88 * 4))
    var item: int32 = 0
    while (item < 88):
      coordinates_x[item] = (item * 31 + (item div 9) * 71 + wave * 17) mod 171
      coordinates_y[item] = (item * 19 + (item div 11) * 97 + wave * 31) mod 147
      item = item + 1
    item = 0
    while (item < 88):
      var other: int32 = 0
      while (other < 88):
        var dx: int32 = coordinates_x[item] - coordinates_x[other]
        var dy: int32 = coordinates_y[item] - coordinates_y[other]
        if (dx < 0):
          dx = 0 - dx
        if (dy < 0):
          dy = 0 - dy
        distance_map[item * 88 + other] = dx + dy
        other = other + 1
      item = item + 1
    var current: int32 = 0
    order_ids[0] = current
    picked[current] = 1
    var pos: int32 = 1
    while (pos < 88):
      var selected: int32 = 0
      var best: int32 = 1000
      item = 0
      while (item < 88):
        var distance: int32 = distance_map[current * 88 + item]
        if (picked[item] == 0 and distance < best):
          selected = item
          best = distance
        item = item + 1
      order_ids[pos] = selected
      picked[selected] = 1
      current = selected
      pos = pos + 1
    var iteration: int32 = 0
    var improving: int32 = 1
    while (iteration < 64 and improving > 0):
      improving = 0
      var left: int32 = 0
      while (left < 86 and improving == 0):
        var a: int32 = order_ids[left]
        var b: int32 = order_ids[left + 1]
        var right: int32 = left + 2
        while (right < 88 and improving == 0):
          var c: int32 = order_ids[right]
          var d: int32 = order_ids[(right + 1) mod 88]
          var old_cost: int32 = distance_map[a * 88 + b] + distance_map[c * 88 + d]
          var new_cost: int32 = distance_map[a * 88 + c] + distance_map[b * 88 + d]
          if (new_cost < old_cost):
            var lo: int32 = left + 1
            var hi: int32 = right
            while (lo < hi):
              var swap: int32 = order_ids[lo]
              order_ids[lo] = order_ids[hi]
              order_ids[hi] = swap
              lo = lo + 1
              hi = hi - 1
            improving = 1
          right = right + 1
        left = left + 1
      iteration = iteration + 1
    pos = 0
    var total: int32 = 0
    while (pos < 88):
      var a: int32 = order_ids[pos]
      var b: int32 = order_ids[(pos + 1) mod 88]
      total = total + distance_map[a * 88 + b]
      digest = mix(digest, a)
      pos = pos + 1
    digest = mix(digest, total)
    wave = wave + 1
  return digest
