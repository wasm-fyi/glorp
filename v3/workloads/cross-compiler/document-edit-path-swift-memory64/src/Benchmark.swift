private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Weighted edit distance and edit-script reconstruction for document revisions.
private var left = InlineArray<320, Int32>(repeating: 0)
private var right = InlineArray<301, Int32>(repeating: 0)
private var score = InlineArray<97263, Int32>(repeating: 0)
private var step = InlineArray<97263, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var revision: Int32 = 0
  while (revision < 12) {
    var i: Int32 = 0
    while (i < 320) {
      left[Int(i)] = ((i / 7) * 8191 + i * 131 + revision * (i % 43)) % 79
      i = i + 1
    }
    var j: Int32 = 0
    while (j < 301) {
      right[Int(j)] = left[Int(j + (j / 63) * 3)]
      if ((j + revision) % 11 == 0) {
        right[Int(j)] = (right[Int(j)] + j) % 79
      }
      j = j + 1
    }
    i = 0
    while (i <= 320) {
      score[Int(i * 302)] = i * 3
      step[Int(i * 302)] = 1
      i = i + 1
    }
    j = 0
    while (j <= 301) {
      score[Int(j)] = j * 4
      step[Int(j)] = 2
      j = j + 1
    }
    i = 1
    while (i <= 320) {
      j = 1
      while (j <= 301) {
        var cell: Int32 = i * 302 + j
        var subCost: Int32 = 6
        if (left[Int(i - 1)] == right[Int(j - 1)]) {
          subCost = 0
        }
        var best: Int32 = score[Int(cell - 303)] + subCost
        var move: Int32 = 0
        if (score[Int(cell - 302)] + 3 < best) {
          best = score[Int(cell - 302)] + 3
          move = 1
        }
        if (score[Int(cell - 1)] + 4 < best) {
          best = score[Int(cell - 1)] + 4
          move = 2
        }
        score[Int(cell)] = best
        step[Int(cell)] = move
        j = j + 1
      }
      i = i + 1
    }
    i = 320
    j = 301
    digest = mix(digest, score[Int(i * 302 + j)])
    while (i != 0 || j != 0) {
      var move: Int32 = step[Int(i * 302 + j)]
      digest = mix(digest, move)
      if (move != 2) {
        i = i - 1
      }
      if (move != 1) {
        j = j - 1
      }
    }
    revision = revision + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
