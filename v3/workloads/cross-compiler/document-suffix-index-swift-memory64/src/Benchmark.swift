private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Builds a suffix automaton for symbolized document blocks and checks streaming substring membership.
private var trans = InlineArray<24576, Int32>(repeating: 0)
private var links = InlineArray<3072, Int32>(repeating: 0)
private var lengths = InlineArray<3072, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var document: Int32 = 0
  while (document < 26) {
    var i: Int32 = 0
    while (i < 24576) {
      trans[Int(i)] = 0
      i = i + 1
    }
    links[Int(1)] = 0
    lengths[Int(1)] = 0
    var used: Int32 = 2
    var last: Int32 = 1
    var pos: Int32 = 0
    while (pos < 1440) {
      var symbol: Int32 = (pos * 31 + (pos / 13) * 19 + document * (pos % 37)) % 8
      var fresh: Int32 = used
      used = used + 1
      lengths[Int(fresh)] = lengths[Int(last)] + 1
      var cursor: Int32 = last
      var updating: Int32 = 1
      while (cursor > 0 && updating > 0) {
        var edge: Int32 = 8 * cursor + symbol
        if (trans[Int(edge)] == 0) {
          trans[Int(edge)] = fresh
          cursor = links[Int(cursor)]
        } else {
          updating = 0
        }
      }
      if (cursor == 0) {
        links[Int(fresh)] = 1
      } else {
        var target: Int32 = trans[Int(8 * cursor + symbol)]
        if (lengths[Int(cursor)] + 1 == lengths[Int(target)]) {
          links[Int(fresh)] = target
        } else {
          var copy: Int32 = used
          used = used + 1
          lengths[Int(copy)] = lengths[Int(cursor)] + 1
          links[Int(copy)] = links[Int(target)]
          i = 0
          while (i < 8) {
            trans[Int(8 * copy + i)] = trans[Int(8 * target + i)]
            i = i + 1
          }
          updating = 1
          while (cursor > 0 && updating > 0) {
            var edge: Int32 = 8 * cursor + symbol
            if (trans[Int(edge)] == target) {
              trans[Int(edge)] = copy
              cursor = links[Int(cursor)]
            } else {
              updating = 0
            }
          }
          links[Int(target)] = copy
          links[Int(fresh)] = copy
        }
      }
      last = fresh
      pos = pos + 1
    }
    var query_id: Int32 = 0
    while (query_id < 512) {
      var origin: Int32 = (query_id * 71 + document * 29) % 1384
      var size: Int32 = 3 + (query_id * 31 + document * 21) % 53
      var state: Int32 = 1
      var matched: Int32 = 0
      while (matched < size && state > 0) {
        pos = origin + matched
        var symbol: Int32 = (pos * 31 + (pos / 13) * 19 + document * (pos % 37)) % 8
        if (query_id % 3 == 0 && matched == size / 2) {
          symbol = (symbol + 3) % 8
        }
        state = trans[Int(8 * state + symbol)]
        if (state > 0) {
          matched = matched + 1
        }
      }
      digest = mix(digest, matched)
      query_id = query_id + 1
    }
    document = document + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
