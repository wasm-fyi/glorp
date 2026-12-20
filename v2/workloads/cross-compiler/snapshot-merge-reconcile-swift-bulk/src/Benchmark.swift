@_extern(c, "clear_words")
private func bulkClear(_ output: UnsafeMutableRawPointer, _ count: Int)

private func mix(_ digest: Int, _ value: Int) -> Int {
    (digest * 31 + value) % 16777213
}

// Reconciles three ordered catalog replicas using revision precedence, deletion tombstones and streamed checksums.
private var keys = InlineArray<3072, Int>(repeating: 0)
private var clocks = InlineArray<3072, Int>(repeating: 0)
private var entries = InlineArray<3072, Int>(repeating: 0)
private var heads = InlineArray<3, Int>(repeating: 0)
@_cdecl("benchmark")
public func benchmark() -> Int {
  var digest = 17
  var shard = 0
  while (shard < 32) {
    var replica = 0
    // Initialize contiguous working buffers before processing the records.
    if 3 > 0 {
      precondition(3 <= 3)
      withUnsafeMutablePointer(to: &heads) { target in
        bulkClear(UnsafeMutableRawPointer(target), 3)
      }
    }
    while (replica < 3) {
      var key = 0
      var index = 0
      while (index < 1024) {
        key = key + (index * 29 + shard * 13 + replica * 7) % 4
        var offset = replica * 1024 + index
        keys[offset] = key
        clocks[offset] = 1 + (key * 17 + index * 37 + shard * 13 + replica * 23) % 213
        entries[offset] = (key * 13 + index * 19 + replica * 31) % 107
        if ((key + replica * 7 + index) % 11 == 0) {
          entries[offset] = 0
        }
        index = index + 1
      }
      replica = replica + 1
    }
    var pending = 1
    while (pending > 0) {
      var key = 8192
      replica = 0
      while (replica < 3) {
        var cursor = heads[replica]
        if (cursor < 1024) {
          var offset = replica * 1024 + cursor
          if (keys[offset] < key) {
            key = keys[offset]
          }
        }
        replica = replica + 1
      }
      if (key == 8192) {
        pending = 0
      } else {
        var winning_clock = 0
        var winning_value = 0
        replica = 0
        while (replica < 3) {
          var cursor = heads[replica]
          var reading = 1
          while (cursor < 1024 && reading > 0) {
            var offset = replica * 1024 + cursor
            if (keys[offset] == key) {
              if (clocks[offset] >= winning_clock) {
                winning_clock = clocks[offset]
                winning_value = entries[offset]
              }
              cursor = cursor + 1
            } else {
              reading = 0
            }
          }
          heads[replica] = cursor
          replica = replica + 1
        }
        if (winning_value > 0) {
          digest = mix(digest, key)
          digest = mix(digest, winning_clock * 113 + winning_value)
        }
      }
    }
    digest = mix(digest, shard)
    shard = shard + 1
  }
  return digest
}
