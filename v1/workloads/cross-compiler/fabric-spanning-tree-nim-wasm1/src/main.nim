{.push checks: off.}

var head_weight: array[257, int32]
var next_edge: array[3073, int32]
var from_node: array[3073, int32]
var to_node: array[3073, int32]
var leader: array[512, int32]
var size_group: array[512, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Builds a minimum-cost fiber network from bucketed survey links with path-compressed disjoint sets.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var district: int32 = 0
  while (district < 24):
    var weight: int32 = 0
    while (weight < 257):
      head_weight[weight] = 0
      weight = weight + 1
    var node_id: int32 = 0
    while (node_id < 512):
      leader[node_id] = node_id
      size_group[node_id] = 1
      node_id = node_id + 1
    var edge: int32 = 1
    while (edge <= 3072):
      var from_id: int32 = (edge * 31 + (edge div 19) * 71 + district * 43) mod 512
      var to_id: int32 = (from_id + 1 + (edge * 173 + district * 13) mod 511) mod 512
      weight = 1 + (edge * 97 + (edge div 37) * 29 + district * 137) mod 256
      if (edge <= 512):
        from_id = edge - 1
        to_id = edge mod 512
      from_node[edge] = from_id
      to_node[edge] = to_id
      next_edge[edge] = head_weight[weight]
      head_weight[weight] = edge
      edge = edge + 1
    var connected: int32 = 0
    var total: int32 = 0
    weight = 1
    while (weight < 257 and connected < 511):
      edge = head_weight[weight]
      while (edge > 0 and connected < 511):
        var a: int32 = from_node[edge]
        var b: int32 = to_node[edge]
        while (leader[a] != a):
          var prior: int32 = leader[a]
          leader[a] = leader[prior]
          a = leader[a]
        while (leader[b] != b):
          var prior: int32 = leader[b]
          leader[b] = leader[prior]
          b = leader[b]
        if (a != b):
          if (size_group[a] < size_group[b]):
            var swap: int32 = a
            a = b
            b = swap
          leader[b] = a
          size_group[a] = size_group[a] + size_group[b]
          connected = connected + 1
          total = total + weight
        edge = next_edge[edge]
      weight = weight + 1
    digest = mix(digest, total)
    digest = mix(digest, connected)
    district = district + 1
  return digest
