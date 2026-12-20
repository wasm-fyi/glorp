private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Reconciles three ordered catalog replicas using revision precedence, deletion tombstones and streamed checksums.
private var keys = InlineArray<3072, Int32>(repeating: 0)
private var clocks = InlineArray<3072, Int32>(repeating: 0)
private var entries = InlineArray<3072, Int32>(repeating: 0)
private var heads = InlineArray<3, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var shard: Int32 = 0
  while (shard < 32) {
    var replica: Int32 = 0
    while (replica < 3) {
      heads[Int(replica)] = 0
      var key: Int32 = 0
      var index: Int32 = 0
      while (index < 1024) {
        key = key + (index * 29 + shard * 13 + replica * 7) % 4
        var offset: Int32 = replica * 1024 + index
        keys[Int(offset)] = key
        clocks[Int(offset)] = 1 + (key * 17 + index * 37 + shard * 13 + replica * 23) % 213
        entries[Int(offset)] = (key * 13 + index * 19 + replica * 31) % 107
        if ((key + replica * 7 + index) % 11 == 0) {
          entries[Int(offset)] = 0
        }
        index = index + 1
      }
      replica = replica + 1
    }
    var pending: Int32 = 1
    while (pending > 0) {
      var key: Int32 = 8192
      replica = 0
      while (replica < 3) {
        var cursor: Int32 = heads[Int(replica)]
        if (cursor < 1024) {
          var offset: Int32 = replica * 1024 + cursor
          if (keys[Int(offset)] < key) {
            key = keys[Int(offset)]
          }
        }
        replica = replica + 1
      }
      if (key == 8192) {
        pending = 0
      } else {
        var winning_clock: Int32 = 0
        var winning_value: Int32 = 0
        replica = 0
        while (replica < 3) {
          var cursor: Int32 = heads[Int(replica)]
          var reading: Int32 = 1
          while (cursor < 1024 && reading > 0) {
            var offset: Int32 = replica * 1024 + cursor
            if (keys[Int(offset)] == key) {
              if (clocks[Int(offset)] >= winning_clock) {
                winning_clock = clocks[Int(offset)]
                winning_value = entries[Int(offset)]
              }
              cursor = cursor + 1
            } else {
              reading = 0
            }
          }
          heads[Int(replica)] = cursor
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

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
