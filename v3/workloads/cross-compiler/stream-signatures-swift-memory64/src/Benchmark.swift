private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Aho-Corasick matching over symbol streams with inherited suffix matches.
private var edge = InlineArray<16384, Int32>(repeating: 0)
private var fail = InlineArray<1024, Int32>(repeating: 0)
private var output = InlineArray<1024, Int32>(repeating: 0)
private var queue = InlineArray<1024, Int32>(repeating: 0)
private func symbol(_ word: Int32, _ offset: Int32, _ dictionary: Int32) -> Int32 {
  return ((word / (offset + 1)) * 37 + (word % (offset + 3)) * 53 + offset * dictionary) % 16
}
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var dictionary: Int32 = 0
  while (dictionary < 16) {
    var i: Int32 = 0
    while (i < 16384) {
      edge[Int(i)] = 0
      i = i + 1
    }
    i = 0
    while (i < 1024) {
      fail[Int(i)] = 0
      output[Int(i)] = 0
      i = i + 1
    }
    var nodes: Int32 = 1
    var word: Int32 = 0
    while (word < 96) {
      var length: Int32 = 2 + (word + dictionary) % 8
      var pos: Int32 = 0
      var state: Int32 = 0
      while (pos < length) {
        var key: Int32 = state * 16 + symbol(word, pos, dictionary)
        if (edge[Int(key)] == 0) {
          edge[Int(key)] = nodes
          nodes = nodes + 1
        }
        state = edge[Int(key)]
        pos = pos + 1
      }
      output[Int(state)] = output[Int(state)] + word + 1
      word = word + 1
    }
    var read: Int32 = 0
    var written: Int32 = 0
    i = 0
    while (i < 16) {
      if (edge[Int(i)] != 0) {
        queue[Int(written)] = edge[Int(i)]
        written = written + 1
      }
      i = i + 1
    }
    while (read < written) {
      var node: Int32 = queue[Int(read)]
      read = read + 1
      i = 0
      while (i < 16) {
        var slot: Int32 = node * 16 + i
        var next: Int32 = edge[Int(slot)]
        var fallback: Int32 = edge[Int(fail[Int(node)] * 16 + i)]
        if (next == 0) {
          edge[Int(slot)] = fallback
        } else {
          fail[Int(next)] = fallback
          output[Int(next)] = output[Int(next)] + output[Int(fallback)]
          queue[Int(written)] = next
          written = written + 1
        }
        i = i + 1
      }
    }
    var state: Int32 = 0
    i = 0
    while (i < 16384) {
      var slot: Int32 = i % 29
      var word: Int32 = (i / 29 * 37 + dictionary * 13) % 96
      var ch: Int32 = ((i * 893 + (i / 7) * 71) / 13) % 16
      if (slot < 2 + (word + dictionary) % 8) {
        ch = symbol(word, slot, dictionary)
      }
      state = edge[Int(state * 16 + ch)]
      digest = mix(digest, output[Int(state)])
      i = i + 1
    }
    dictionary = dictionary + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
