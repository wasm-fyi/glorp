{.push checks: off.}

var token_stream: array[8192, int32]
var costs: array[128, int32]
var leaves: array[128, int32]
var multiplier: array[128, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Parses nested assembly expressions into checked material costs, leaf counts and component depth.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var plant: int32 = 0
  while (plant < 30):
    var used: int32 = 0
    var batch: int32 = 0
    while (batch < 128):
      var layers: int32 = 1 + (batch * 37 + plant * 13) mod 9
      var level: int32 = 0
      while (level < layers):
        var count: int32 = 1 + (batch * 7 + level * 17 + plant * 13) mod 3
        token_stream[used] = 1000 + count
        token_stream[used + 1] = 13 + (batch * 19 + level * 31 + plant * 43) mod 113
        used = used + 2
        level = level + 1
      level = layers
      while (level > 0):
        level = level - 1
        token_stream[used] = 21 + (batch * 17 + level * 13 + plant * 37) mod 107
        token_stream[used + 1] = 0
        used = used + 2
      batch = batch + 1
    var pos: int32 = 0
    var depth: int32 = 0
    var most_nested: int32 = 0
    var total_cost: int32 = 0
    var total_leaves: int32 = 0
    while (pos < used):
      var token: int32 = token_stream[pos]
      if (token >= 1000):
        costs[depth] = 0
        leaves[depth] = 0
        multiplier[depth] = token - 1000
        depth = depth + 1
        if (depth > most_nested):
          most_nested = depth
      elif (token == 0):
        depth = depth - 1
        var product: int32 = costs[depth] * multiplier[depth]
        var count: int32 = leaves[depth] * multiplier[depth]
        if (depth == 0):
          total_cost = total_cost + product
          total_leaves = total_leaves + count
          digest = mix(digest, product)
          digest = mix(digest, count)
        else:
          costs[depth - 1] = costs[depth - 1] + product
          leaves[depth - 1] = leaves[depth - 1] + count
      else:
        costs[depth - 1] = costs[depth - 1] + token
        leaves[depth - 1] = leaves[depth - 1] + 1
      pos = pos + 1
    digest = mix(digest, total_cost mod 16777213)
    digest = mix(digest, total_leaves)
    digest = mix(digest, most_nested)
    plant = plant + 1
  return digest
