@_extern(c, "clear_words")
private func bulkClear(_ output: UnsafeMutableRawPointer, _ count: Int)

private func mix(_ digest: Int, _ value: Int) -> Int {
    (digest * 31 + value) % 16777213
}

// Merges independently sorted log runs with a stable tournament tree and aggregates equal timestamp buckets.
private var run_key = InlineArray<4096, Int>(repeating: 0)
private var run_amount = InlineArray<4096, Int>(repeating: 0)
private var cursors = InlineArray<16, Int>(repeating: 0)
private var winners = InlineArray<32, Int>(repeating: 0)
@_cdecl("benchmark")
public func benchmark() -> Int {
  var digest = 17
  var day = 0
  while (day < 24) {
    var run_id = 0
    // Initialize contiguous working buffers before processing the records.
    if 16 > 0 {
      precondition(16 <= 16)
      withUnsafeMutablePointer(to: &cursors) { target in
        bulkClear(UnsafeMutableRawPointer(target), 16)
      }
    }
    while (run_id < 16) {
      var timestamp = (run_id * 19 + day * 13) % 59
      var index = 0
      while (index < 256) {
        timestamp = timestamp + (run_id * 37 + index * 97 + day * 71 + (index / 19) * 13) % 9
        var offset = run_id * 256 + index
        run_key[offset] = timestamp
        run_amount[offset] = (run_id * 19 + index * 23 + day * 17) % 101 + 1
        index = index + 1
      }
      winners[16 + run_id] = run_id
      run_id = run_id + 1
    }
    var node_id = 15
    while (node_id > 0) {
      var left = winners[2 * node_id]
      var right = winners[2 * node_id + 1]
      var candidate = right
      if (run_key[256 * left] <= run_key[256 * right]) {
        candidate = left
      }
      winners[node_id] = candidate
      node_id = node_id - 1
    }
    var last_key = 16384
    var quantity = 0
    var input_count = 0
    while (input_count < 4096) {
      run_id = winners[1]
      var cursor = cursors[run_id]
      var offset = run_id * 256 + cursor
      var key = run_key[offset]
      if (key != last_key) {
        if (quantity > 0) {
          digest = mix(digest, last_key)
          digest = mix(digest, quantity)
        }
        last_key = key
        quantity = 0
      }
      quantity = quantity + run_amount[offset]
      digest = mix(digest, run_id)
      cursors[run_id] = cursor + 1
      node_id = (16 + run_id) / 2
      while (node_id > 0) {
        var left = winners[2 * node_id]
        var right = winners[2 * node_id + 1]
        var left_key = 16384
        var right_key = 16384
        var front = cursors[left]
        if (front < 256) {
          left_key = run_key[256 * left + front]
        }
        front = cursors[right]
        if (front < 256) {
          right_key = run_key[256 * right + front]
        }
        var candidate = right
        if (left_key <= right_key) {
          candidate = left
        }
        winners[node_id] = candidate
        node_id = node_id / 2
      }
      input_count = input_count + 1
    }
    digest = mix(digest, last_key)
    digest = mix(digest, quantity)
    day = day + 1
  }
  return digest
}
