@_extern(c, "copy_document_run")
private func copyDocumentRun(_ output: UnsafeMutableRawPointer, _ input: UnsafeRawPointer, _ count: Int)

private func mix(_ digest: Int, _ value: Int) -> Int {
    (digest * 31 + value) % 16777213
}

// Weighted edit distance and edit-script reconstruction for document revisions.
private var left = InlineArray<320, Int>(repeating: 0)
private var right = InlineArray<301, Int>(repeating: 0)
private var score = InlineArray<97263, Int>(repeating: 0)
private var step = InlineArray<97263, Int>(repeating: 0)
@_cdecl("benchmark")
public func benchmark() -> Int {
  var digest = 17
  var revision = 0
  while (revision < 12) {
    var i = 0
    while (i < 320) {
      left[i] = ((i / 7) * 8191 + i * 131 + revision * (i % 43)) % 79
      i = i + 1
    }
    var j = 0
    // Retain contiguous unchanged spans, then apply the occasional replacement.
    while j < 301 {
      let sourceStart = j + (j / 63) * 3
      let end = min(j + 63, 301)
      let count = end - j
      withUnsafeMutablePointer(to: &right) { output in
        withUnsafePointer(to: &left) { input in
          copyDocumentRun(UnsafeMutableRawPointer(output).advanced(by: j * MemoryLayout<Int>.stride),
            UnsafeRawPointer(input).advanced(by: sourceStart * MemoryLayout<Int>.stride), count)
        }
      }
      while j < end {
        if ((j + revision) % 11 == 0) {
          right[j] = (right[j] + j) % 79
        }
        j += 1
      }
    }
    i = 0
    while (i <= 320) {
      score[i * 302] = i * 3
      step[i * 302] = 1
      i = i + 1
    }
    j = 0
    while (j <= 301) {
      score[j] = j * 4
      step[j] = 2
      j = j + 1
    }
    i = 1
    while (i <= 320) {
      j = 1
      while (j <= 301) {
        var cell = i * 302 + j
        var subCost = 6
        if (left[i - 1] == right[j - 1]) {
          subCost = 0
        }
        var best = score[cell - 303] + subCost
        var move = 0
        if (score[cell - 302] + 3 < best) {
          best = score[cell - 302] + 3
          move = 1
        }
        if (score[cell - 1] + 4 < best) {
          best = score[cell - 1] + 4
          move = 2
        }
        score[cell] = best
        step[cell] = move
        j = j + 1
      }
      i = i + 1
    }
    i = 320
    j = 301
    digest = mix(digest, score[i * 302 + j])
    while (i != 0 || j != 0) {
      var move = step[i * 302 + j]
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
