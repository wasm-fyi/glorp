{.push checks: off.}

var min_x: array[512, int32]
var max_x: array[512, int32]
var min_y: array[512, int32]
var max_y: array[512, int32]
var pending: array[512, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Builds a static bounding-volume tree and enumerates candidate occluders for fixed-point visibility rays.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var scene: int32 = 0
  while (scene < 26):
    var item: int32 = 0
    while (item < 256):
      var sector_x: int32 = (item div 16) mod 4
      var sector_y: int32 = (item div 64) mod 4
      var x: int32 = sector_x * 128 + (item * 97 + scene * 71) mod 113
      var y: int32 = sector_y * 128 + (item * 71 + scene * 97) mod 113
      min_x[256 + item] = x
      min_y[256 + item] = y
      max_x[256 + item] = x + 4 + (item * 43 + scene * 17) mod 29
      max_y[256 + item] = y + 4 + (item * 37 + scene * 23) mod 25
      item = item + 1
    var node_id: int32 = 255
    while (node_id > 0):
      var left: int32 = 2 * node_id
      var right: int32 = left + 1
      min_x[node_id] = min_x[left]
      min_y[node_id] = min_y[left]
      max_x[node_id] = max_x[left]
      max_y[node_id] = max_y[left]
      if (min_x[right] < min_x[node_id]):
        min_x[node_id] = min_x[right]
      if (min_y[right] < min_y[node_id]):
        min_y[node_id] = min_y[right]
      if (max_x[right] > max_x[node_id]):
        max_x[node_id] = max_x[right]
      if (max_y[right] > max_y[node_id]):
        max_y[node_id] = max_y[right]
      node_id = node_id - 1
    var ray_id: int32 = 0
    while (ray_id < 320):
      var x: int32 = (ray_id * 29 + scene * 47) mod 99
      var y: int32 = (ray_id * 31 + scene * 67 + (ray_id div 17) * 13) mod 512
      var slope: int32 = (ray_id * 53 + scene * 23) mod 145 - 72
      var hits: int32 = 0
      var hit_ids: int32 = 0
      pending[0] = 1
      var depth: int32 = 1
      while (depth > 0):
        depth = depth - 1
        node_id = pending[depth]
        var start_x: int32 = min_x[node_id]
        var stop_x: int32 = max_x[node_id]
        if (x > start_x):
          start_x = x
        if (start_x <= stop_x):
          var at_start: int32 = 64 * y + slope * (start_x - x)
          var at_stop: int32 = 64 * y + slope * (stop_x - x)
          var bottom: int32 = at_start
          var top: int32 = at_stop
          if (at_start > at_stop):
            bottom = at_stop
            top = at_start
          if (top >= 64 * min_y[node_id] and bottom <= 64 * max_y[node_id]):
            if (node_id >= 256):
              hits = hits + 1
              hit_ids = hit_ids + node_id - 255
            else:
              pending[depth] = 2 * node_id + 1
              pending[depth + 1] = 2 * node_id
              depth = depth + 2
      digest = mix(digest, hits)
      digest = mix(digest, hit_ids)
      ray_id = ray_id + 1
    scene = scene + 1
  return digest
