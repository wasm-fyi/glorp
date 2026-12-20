private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Parses nested assembly expressions into checked material costs, leaf counts and component depth.
private var token_stream = InlineArray<8192, Int32>(repeating: 0)
private var costs = InlineArray<128, Int32>(repeating: 0)
private var leaves = InlineArray<128, Int32>(repeating: 0)
private var multiplier = InlineArray<128, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var plant: Int32 = 0
  while (plant < 30) {
    var used: Int32 = 0
    var batch: Int32 = 0
    while (batch < 128) {
      var layers: Int32 = 1 + (batch * 37 + plant * 13) % 9
      var level: Int32 = 0
      while (level < layers) {
        var count: Int32 = 1 + (batch * 7 + level * 17 + plant * 13) % 3
        token_stream[Int(used)] = 1000 + count
        token_stream[Int(used + 1)] = 13 + (batch * 19 + level * 31 + plant * 43) % 113
        used = used + 2
        level = level + 1
      }
      level = layers
      while (level > 0) {
        level = level - 1
        token_stream[Int(used)] = 21 + (batch * 17 + level * 13 + plant * 37) % 107
        token_stream[Int(used + 1)] = 0
        used = used + 2
      }
      batch = batch + 1
    }
    var pos: Int32 = 0
    var depth: Int32 = 0
    var most_nested: Int32 = 0
    var total_cost: Int32 = 0
    var total_leaves: Int32 = 0
    while (pos < used) {
      var token: Int32 = token_stream[Int(pos)]
      if (token >= 1000) {
        costs[Int(depth)] = 0
        leaves[Int(depth)] = 0
        multiplier[Int(depth)] = token - 1000
        depth = depth + 1
        if (depth > most_nested) {
          most_nested = depth
        }
      } else if (token == 0) {
        depth = depth - 1
        var product: Int32 = costs[Int(depth)] * multiplier[Int(depth)]
        var count: Int32 = leaves[Int(depth)] * multiplier[Int(depth)]
        if (depth == 0) {
          total_cost = total_cost + product
          total_leaves = total_leaves + count
          digest = mix(digest, product)
          digest = mix(digest, count)
        } else {
          costs[Int(depth - 1)] = costs[Int(depth - 1)] + product
          leaves[Int(depth - 1)] = leaves[Int(depth - 1)] + count
        }
      } else {
        costs[Int(depth - 1)] = costs[Int(depth - 1)] + token
        leaves[Int(depth - 1)] = leaves[Int(depth - 1)] + 1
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

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
