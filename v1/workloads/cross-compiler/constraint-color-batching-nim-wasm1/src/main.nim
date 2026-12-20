{.push checks: off.}

var incident: array[1536, int32]
var incidence_next: array[3072, int32]
var incidence_item: array[3072, int32]
var forbidden: array[128, int32]
var batch_color: array[1536, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Schedules conflicting simulation constraints into independent update batches using greedy incidence coloring.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var scene: int32 = 0
  while (scene < 32):
    var node_id: int32 = 0
    while (node_id < 1536):
      incident[node_id] = 0
      node_id = node_id + 1
    var color: int32 = 0
    while (color < 128):
      forbidden[color] = 0
      color = color + 1
    var edge: int32 = 0
    while (edge < 1536):
      var first: int32 = (edge * 71 + (edge div 11) * 47 + scene * 29) mod 1536
      var second: int32 = (first + 1 + (edge * 31 + scene * 17) mod 53) mod 1536
      var side_id: int32 = 0
      while (side_id < 2):
        node_id = first
        if (side_id == 1):
          node_id = second
        var item: int32 = incident[node_id]
        while (item > 0):
          var prev: int32 = incidence_item[item - 1]
          color = batch_color[prev]
          forbidden[color] = edge + 1
          item = incidence_next[item - 1]
        side_id = side_id + 1
      color = 0
      while (forbidden[color] == edge + 1):
        color = color + 1
      batch_color[edge] = color
      var base: int32 = 2 * edge
      incidence_item[base] = edge
      incidence_item[base + 1] = edge
      incidence_next[base] = incident[first]
      incidence_next[base + 1] = incident[second]
      incident[first] = base + 1
      incident[second] = base + 2
      digest = mix(digest, color)
      edge = edge + 1
    scene = scene + 1
  return digest
