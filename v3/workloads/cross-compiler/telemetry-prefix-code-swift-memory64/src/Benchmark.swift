private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Builds a deterministic Huffman tree for telemetry symbols and traverses its emitted prefix codes.
private var weights = InlineArray<128, Int32>(repeating: 0)
private var parent_node = InlineArray<128, Int32>(repeating: 0)
private var left_child = InlineArray<128, Int32>(repeating: 0)
private var right_child = InlineArray<128, Int32>(repeating: 0)
private var active = InlineArray<128, Int32>(repeating: 0)
private var path_bits = InlineArray<64, Int32>(repeating: 0)
private var symbols = InlineArray<1024, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var segment: Int32 = 0
  while (segment < 30) {
    var i: Int32 = 0
    while (i < 128) {
      active[Int(i)] = 0
      weights[Int(i)] = 0
      parent_node[Int(i)] = 0
      i = i + 1
    }
    i = 0
    while (i < 1024) {
      var symbol: Int32 = (i * 71 + segment * 17 + (i / 19) * 13) % 64
      if (i % 7 < 4) {
        symbol = (i * 3 + segment * 11 + (i / 13) * 17) % 19
      }
      symbols[Int(i)] = symbol
      weights[Int(symbol)] = weights[Int(symbol)] + 1
      active[Int(symbol)] = 1
      i = i + 1
    }
    var used: Int32 = 64
    var creating: Int32 = 1
    var root: Int32 = 0
    while (creating > 0) {
      var first: Int32 = 128
      var second: Int32 = 128
      var first_cost: Int32 = 2048
      var second_cost: Int32 = 2048
      i = 0
      while (i < used) {
        if (active[Int(i)] == 1) {
          var cost: Int32 = weights[Int(i)]
          if (cost < first_cost) {
            second_cost = first_cost
            second = first
            first_cost = cost
            first = i
          } else if (cost < second_cost) {
            second_cost = cost
            second = i
          }
        }
        i = i + 1
      }
      if (second == 128) {
        creating = 0
        root = first
      } else {
        weights[Int(used)] = first_cost + second_cost
        parent_node[Int(first)] = used
        parent_node[Int(second)] = used
        left_child[Int(used)] = first
        right_child[Int(used)] = second
        active[Int(first)] = 0
        active[Int(second)] = 0
        active[Int(used)] = 1
        used = used + 1
      }
    }
    var bit_count: Int32 = 0
    i = 0
    while (i < 1024) {
      var symbol: Int32 = symbols[Int(i)]
      var depth: Int32 = 0
      var node_id: Int32 = symbol
      while (node_id != root) {
        var parent: Int32 = parent_node[Int(node_id)]
        var branch: Int32 = 0
        if (right_child[Int(parent)] == node_id) {
          branch = 1
        }
        path_bits[Int(depth)] = branch
        depth = depth + 1
        node_id = parent
      }
      bit_count = bit_count + depth
      node_id = root
      while (depth > 0) {
        depth = depth - 1
        if (path_bits[Int(depth)] == 0) {
          node_id = left_child[Int(node_id)]
        } else {
          node_id = right_child[Int(node_id)]
        }
      }
      digest = mix(digest, node_id)
      i = i + 1
    }
    digest = mix(digest, bit_count)
    segment = segment + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
