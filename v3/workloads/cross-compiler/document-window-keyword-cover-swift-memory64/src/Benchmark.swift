private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Locates shortest keyword-multiset windows in classified document blocks with streaming frequency updates.
private var terms = InlineArray<2048, Int32>(repeating: 0)
private var required = InlineArray<64, Int32>(repeating: 0)
private var seen = InlineArray<64, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var volume: Int32 = 0
  while (volume < 26) {
    var pos: Int32 = 0
    while (pos < 2048) {
      terms[Int(pos)] = (pos * 23 + (pos / 11) * 73 + volume * 19 + (pos / 91) * volume) % 64
      pos = pos + 1
    }
    var request: Int32 = 0
    while (request < 80) {
      var term: Int32 = 0
      while (term < 64) {
        required[Int(term)] = 0
        seen[Int(term)] = 0
        term = term + 1
      }
      var remaining: Int32 = 5 + request % 11
      var size: Int32 = remaining
      var keyword: Int32 = 0
      while (keyword < size) {
        term = (request * 137 + keyword * 71 + (keyword / 3) * 31 + volume * 97) % 64
        required[Int(term)] = required[Int(term)] + 1
        keyword = keyword + 1
      }
      var left: Int32 = 0
      var right: Int32 = 0
      var best: Int32 = 2049
      var earliest: Int32 = 2048
      while (right < 2048) {
        term = terms[Int(right)]
        if (seen[Int(term)] < required[Int(term)]) {
          remaining = remaining - 1
        }
        seen[Int(term)] = seen[Int(term)] + 1
        while (remaining == 0) {
          var length: Int32 = right - left + 1
          if (length < best) {
            best = length
            earliest = left
          }
          term = terms[Int(left)]
          seen[Int(term)] = seen[Int(term)] - 1
          if (seen[Int(term)] < required[Int(term)]) {
            remaining = remaining + 1
          }
          left = left + 1
        }
        right = right + 1
      }
      digest = mix(digest, earliest)
      digest = mix(digest, best)
      request = request + 1
    }
    volume = volume + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
