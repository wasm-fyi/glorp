package main

token_stream: [8192]i32
costs: [128]i32
leaves: [128]i32
multiplier: [128]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Parses nested assembly expressions into checked material costs, leaf counts and component depth.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  plant: i32 = 0
  for (plant < 30) {
    used: i32 = 0
    batch: i32 = 0
    for (batch < 128) {
      layers: i32 = 1 + (batch * 37 + plant * 13) % 9
      level: i32 = 0
      for (level < layers) {
        count: i32 = 1 + (batch * 7 + level * 17 + plant * 13) % 3
        token_stream[used] = 1000 + count
        token_stream[used + 1] = 13 + (batch * 19 + level * 31 + plant * 43) % 113
        used = used + 2
        level = level + 1
      }
      level = layers
      for (level > 0) {
        level = level - 1
        token_stream[used] = 21 + (batch * 17 + level * 13 + plant * 37) % 107
        token_stream[used + 1] = 0
        used = used + 2
      }
      batch = batch + 1
    }
    pos: i32 = 0
    depth: i32 = 0
    most_nested: i32 = 0
    total_cost: i32 = 0
    total_leaves: i32 = 0
    for (pos < used) {
      token: i32 = token_stream[pos]
      if (token >= 1000) {
        costs[depth] = 0
        leaves[depth] = 0
        multiplier[depth] = token - 1000
        depth = depth + 1
        if (depth > most_nested) {
          most_nested = depth
        }
      } else if (token == 0) {
        depth = depth - 1
        product: i32 = costs[depth] * multiplier[depth]
        count: i32 = leaves[depth] * multiplier[depth]
        if (depth == 0) {
          total_cost = total_cost + product
          total_leaves = total_leaves + count
          digest = mix(digest, product)
          digest = mix(digest, count)
        } else {
          costs[depth - 1] = costs[depth - 1] + product
          leaves[depth - 1] = leaves[depth - 1] + count
        }
      } else {
        costs[depth - 1] = costs[depth - 1] + token
        leaves[depth - 1] = leaves[depth - 1] + 1
      }
      pos = pos + 1
    }
    digest = mix(digest, total_cost % 16777213)
    digest = mix(digest, total_leaves)
    digest = mix(digest, most_nested)
    plant = plant + 1
  }
  return digest
}
