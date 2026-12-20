private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Resolves bounded municipal pipe throughput with residual augmenting paths and saturated outlet accounting.
private var residual = InlineArray<2304, Int32>(repeating: 0)
private var queue = InlineArray<48, Int32>(repeating: 0)
private var parent_node = InlineArray<48, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var network: Int32 = 0
  while (network < 25) {
    var i: Int32 = 0
    while (i < 2304) {
      residual[Int(i)] = 0
      i = i + 1
    }
    var node_id: Int32 = 1
    while (node_id < 47) {
      if (node_id < 13) {
        residual[Int(node_id)] = 6 + (node_id * 19 + network * 23) % 37
      }
      if (node_id > 34) {
        residual[Int(node_id * 48 + 47)] = 9 + (node_id * 43 + network * 11) % 29
      }
      var target: Int32 = node_id + 1
      while (target < 47) {
        if ((node_id * 31 + target * 19 + network * 11) % 83 < 11 || target == node_id + 1) {
          residual[Int(node_id * 48 + target)] = 1 + (node_id * 13 + target * 29 + network * 37) % 24
        }
        target = target + 1
      }
      node_id = node_id + 1
    }
    var total: Int32 = 0
    var searching: Int32 = 1
    while (searching > 0) {
      i = 0
      while (i < 48) {
        parent_node[Int(i)] = -1
        i = i + 1
      }
      parent_node[Int(0)] = 0
      queue[Int(0)] = 0
      var read_index: Int32 = 0
      var write_index: Int32 = 1
      while (read_index < write_index && parent_node[Int(47)] < 0) {
        node_id = queue[Int(read_index)]
        var target: Int32 = 0
        while (target < 48) {
          if (parent_node[Int(target)] < 0 && residual[Int(node_id * 48 + target)] > 0) {
            parent_node[Int(target)] = node_id
            queue[Int(write_index)] = target
            write_index = write_index + 1
          }
          target = target + 1
        }
        read_index = read_index + 1
      }
      if (parent_node[Int(47)] < 0) {
        searching = 0
      } else {
        var water: Int32 = 1000
        node_id = 47
        while (node_id > 0) {
          var from_id: Int32 = parent_node[Int(node_id)]
          var capacity: Int32 = residual[Int(from_id * 48 + node_id)]
          if (capacity < water) {
            water = capacity
          }
          node_id = from_id
        }
        node_id = 47
        while (node_id > 0) {
          var from_id: Int32 = parent_node[Int(node_id)]
          var forward_index: Int32 = from_id * 48 + node_id
          var reverse_index: Int32 = node_id * 48 + from_id
          residual[Int(forward_index)] = residual[Int(forward_index)] - water
          residual[Int(reverse_index)] = residual[Int(reverse_index)] + water
          node_id = from_id
        }
        total = total + water
      }
    }
    digest = mix(digest, total)
    network = network + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
