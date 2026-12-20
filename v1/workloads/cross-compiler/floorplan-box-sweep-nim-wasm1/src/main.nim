{.push checks: off.}

var head_at: array[256, int32]
var next_box: array[1025, int32]
var right_edge: array[1025, int32]
var top_edge: array[1025, int32]
var bottom_edge: array[1025, int32]
var active_box: array[1025, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Counts intersecting service zones in building plans with bucketed start events and an active box set.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var floor_id: int32 = 0
  while (floor_id < 24):
    var x: int32 = 0
    while (x < 256):
      head_at[x] = 0
      x = x + 1
    var box: int32 = 1
    while (box <= 1024):
      x = ((box * 37 + floor_id * 43) + (box div 13) * 17) mod 256
      var y: int32 = (box * 79 + floor_id * 11 + (box mod 17) * 7) mod 512
      right_edge[box] = x + 2 + (box * 13 + floor_id) mod 35
      bottom_edge[box] = y
      top_edge[box] = y + 2 + (box * 11 + floor_id * 17) mod 50
      next_box[box] = head_at[x]
      head_at[x] = box
      box = box + 1
    var active_count: int32 = 0
    x = 0
    while (x < 256):
      var old: int32 = 0
      var kept: int32 = 0
      while (old < active_count):
        box = active_box[old]
        if (right_edge[box] > x):
          active_box[kept] = box
          kept = kept + 1
        old = old + 1
      active_count = kept
      box = head_at[x]
      while (box > 0):
        var overlaps: int32 = 0
        var covered: int32 = 0
        var i: int32 = 0
        while (i < active_count):
          var other: int32 = active_box[i]
          var y_lo: int32 = bottom_edge[box]
          var y_hi: int32 = top_edge[box]
          if (bottom_edge[other] > y_lo):
            y_lo = bottom_edge[other]
          if (top_edge[other] < y_hi):
            y_hi = top_edge[other]
          if (y_lo < y_hi):
            overlaps = overlaps + 1
            var right: int32 = right_edge[box]
            if (right_edge[other] < right):
              right = right_edge[other]
            covered = covered + (right - x) * (y_hi - y_lo)
          i = i + 1
        digest = mix(digest, overlaps)
        digest = mix(digest, covered)
        active_box[active_count] = box
        active_count = active_count + 1
        box = next_box[box]
      x = x + 1
    floor_id = floor_id + 1
  return digest
