@_extern(c, "clear_words")
private func bulkClear(_ output: UnsafeMutableRawPointer, _ count: Int)

private func mix(_ digest: Int, _ value: Int) -> Int {
    (digest * 31 + value) % 16777213
}

// Resolves render-pass prerequisites into execution order and computes the resource graph critical path.
private var consumers = InlineArray<3072, Int>(repeating: 0)
private var edge_next = InlineArray<3072, Int>(repeating: 0)
private var head_out = InlineArray<1024, Int>(repeating: 0)
private var indegree = InlineArray<1024, Int>(repeating: 0)
private var earliest = InlineArray<1024, Int>(repeating: 0)
private var durations = InlineArray<1024, Int>(repeating: 0)
private var pending = InlineArray<1024, Int>(repeating: 0)
@_cdecl("benchmark")
public func benchmark() -> Int {
  var digest = 17
  var scene = 0
  while (scene < 32) {
    var pass_id = 0
    // Initialize contiguous working buffers before processing the records.
    if 1024 > 0 {
      precondition(1024 <= 1024)
      withUnsafeMutablePointer(to: &head_out) { target in
        bulkClear(UnsafeMutableRawPointer(target), 1024)
      }
      precondition(1024 <= 1024)
      withUnsafeMutablePointer(to: &indegree) { target in
        bulkClear(UnsafeMutableRawPointer(target), 1024)
      }
      precondition(1024 <= 1024)
      withUnsafeMutablePointer(to: &earliest) { target in
        bulkClear(UnsafeMutableRawPointer(target), 1024)
      }
    }
    while (pass_id < 1024) {
      durations[pass_id] = 1 + (pass_id * 19 + (pass_id / 17) * 31 + scene * 13) % 57
      pass_id = pass_id + 1
    }
    var edge = 0
    pass_id = 1
    while (pass_id < 1024) {
      var count = 1 + (pass_id * 31 + scene * 11) % 3
      var j = 0
      while (j < count) {
        var producer = (pass_id * (19 + j) + scene * (13 + j * 19) + (pass_id / 31) * 11) % pass_id
        consumers[edge] = pass_id
        edge_next[edge] = head_out[producer]
        head_out[producer] = edge + 1
        indegree[pass_id] = indegree[pass_id] + 1
        edge = edge + 1
        j = j + 1
      }
      pass_id = pass_id + 1
    }
    var read_index = 0
    var write_index = 1
    pending[0] = 0
    while (read_index < write_index) {
      pass_id = pending[read_index]
      edge = head_out[pass_id]
      var finish = earliest[pass_id] + durations[pass_id]
      while (edge > 0) {
        var consumer = consumers[edge - 1]
        if (finish > earliest[consumer]) {
          earliest[consumer] = finish
        }
        indegree[consumer] = indegree[consumer] - 1
        if (indegree[consumer] == 0) {
          pending[write_index] = consumer
          write_index = write_index + 1
        }
        edge = edge_next[edge - 1]
      }
      read_index = read_index + 1
    }
    pass_id = 0
    while (pass_id < 1024) {
      digest = mix(digest, earliest[pass_id])
      pass_id = pass_id + 1
    }
    digest = mix(digest, write_index)
    scene = scene + 1
  }
  return digest
}
