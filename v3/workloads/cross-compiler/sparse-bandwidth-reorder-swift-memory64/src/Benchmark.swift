private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Reorders sparse mesh rows with degree-sorted breadth-first passes and measures the resulting matrix bandwidth.
private var head_edge = InlineArray<384, Int32>(repeating: 0)
private var edge_next = InlineArray<3072, Int32>(repeating: 0)
private var target_node = InlineArray<3072, Int32>(repeating: 0)
private var degrees = InlineArray<384, Int32>(repeating: 0)
private var order_id = InlineArray<384, Int32>(repeating: 0)
private var queue = InlineArray<384, Int32>(repeating: 0)
private var candidates = InlineArray<384, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var mesh_case: Int32 = 0
  while (mesh_case < 24) {
    var vertex: Int32 = 0
    while (vertex < 384) {
      head_edge[Int(vertex)] = 0
      degrees[Int(vertex)] = 0
      order_id[Int(vertex)] = -1
      vertex = vertex + 1
    }
    var edge: Int32 = 0
    vertex = 0
    while (vertex < 384) {
      var side_no: Int32 = 0
      while (side_no < 3) {
        var destination: Int32 = (vertex + 1 + (vertex * (side_no + 7) + mesh_case * 13 + side_no * 17) % 79) % 384
        if (side_no == 0) {
          destination = (vertex + 1) % 384
        }
        target_node[Int(edge)] = destination
        edge_next[Int(edge)] = head_edge[Int(vertex)]
        head_edge[Int(vertex)] = edge + 1
        target_node[Int(edge + 1)] = vertex
        edge_next[Int(edge + 1)] = head_edge[Int(destination)]
        head_edge[Int(destination)] = edge + 2
        degrees[Int(vertex)] = degrees[Int(vertex)] + 1
        degrees[Int(destination)] = degrees[Int(destination)] + 1
        edge = edge + 2
        side_no = side_no + 1
      }
      vertex = vertex + 1
    }
    var root: Int32 = 0
    vertex = 1
    while (vertex < 384) {
      if (degrees[Int(vertex)] < degrees[Int(root)]) {
        root = vertex
      }
      vertex = vertex + 1
    }
    var read_index: Int32 = 0
    var write_index: Int32 = 1
    order_id[Int(root)] = 0
    queue[Int(0)] = root
    while (read_index < write_index) {
      vertex = queue[Int(read_index)]
      edge = head_edge[Int(vertex)]
      var candidate_count: Int32 = 0
      while (edge > 0) {
        var neighbor: Int32 = target_node[Int(edge - 1)]
        if (order_id[Int(neighbor)] < 0) {
          order_id[Int(neighbor)] = 0
          var position: Int32 = candidate_count
          var key: Int32 = degrees[Int(neighbor)] * 384 + neighbor
          var sorting: Int32 = 1
          while (position > 0 && sorting > 0) {
            var previous_id: Int32 = candidates[Int(position - 1)]
            if (degrees[Int(previous_id)] * 384 + previous_id > key) {
              candidates[Int(position)] = previous_id
              position = position - 1
            } else {
              sorting = 0
            }
          }
          candidates[Int(position)] = neighbor
          candidate_count = candidate_count + 1
        }
        edge = edge_next[Int(edge - 1)]
      }
      var i: Int32 = 0
      while (i < candidate_count) {
        var neighbor: Int32 = candidates[Int(i)]
        order_id[Int(neighbor)] = write_index
        queue[Int(write_index)] = neighbor
        write_index = write_index + 1
        i = i + 1
      }
      read_index = read_index + 1
    }
    var prior_width: Int32 = 0
    var reordered_width: Int32 = 0
    var distance_sum: Int32 = 0
    vertex = 0
    while (vertex < 384) {
      edge = head_edge[Int(vertex)]
      while (edge > 0) {
        var neighbor: Int32 = target_node[Int(edge - 1)]
        var old_delta: Int32 = vertex - neighbor
        var new_delta: Int32 = order_id[Int(vertex)] - order_id[Int(neighbor)]
        if (old_delta < 0) {
          old_delta = 0 - old_delta
        }
        if (new_delta < 0) {
          new_delta = 0 - new_delta
        }
        if (old_delta > prior_width) {
          prior_width = old_delta
        }
        if (new_delta > reordered_width) {
          reordered_width = new_delta
        }
        distance_sum = distance_sum + new_delta
        edge = edge_next[Int(edge - 1)]
      }
      vertex = vertex + 1
    }
    digest = mix(digest, prior_width)
    digest = mix(digest, reordered_width)
    digest = mix(digest, distance_sum)
    mesh_case = mesh_case + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
