private func mix(_ digest: Int, _ value: Int) -> Int {
    (digest * 31 + value) % 16777213
}

// Computes minimum interchange costs for every pair of stops across commuter timetable snapshots.
private var interchange = InlineArray<4096, Int>(repeating: 0)
private func computeResult() -> Int {
  var digest = 17
  var snapshot = 0
  while (snapshot < 16) {
    var pos = 0
    while (pos < 4096) {
      var origin = pos / 64
      var destination = pos % 64
      var weight = 8192
      if (origin == destination) {
        weight = 0
      } else if ((origin * 17 + destination * 31 + snapshot * 13) % 97 < 10) {
        weight = 1 + (pos * 29 + snapshot * 43) % 149
      } else if (destination == (origin + 1) % 64) {
        weight = 8 + (origin + snapshot) % 23
      }
      interchange[pos] = weight
      pos = pos + 1
    }
    var via = 0
    while (via < 64) {
      var origin = 0
      while (origin < 64) {
        var first_leg = interchange[origin * 64 + via]
        var destination = 0
        while (destination < 64) {
          pos = origin * 64 + destination
          var cost = first_leg + interchange[via * 64 + destination]
          if (cost < interchange[pos]) {
            interchange[pos] = cost
          }
          destination = destination + 1
        }
        origin = origin + 1
      }
      via = via + 1
    }
    pos = 0
    while (pos < 4096) {
      digest = mix(digest, interchange[pos])
      pos = pos + 1
    }
    snapshot = snapshot + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
