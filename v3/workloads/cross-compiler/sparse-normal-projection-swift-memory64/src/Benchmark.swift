private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Applies sparse normal equations with row weights and regularization to successive reconstruction frames.
private var column_index = InlineArray<5120, Int32>(repeating: 0)
private var matrix_entry = InlineArray<5120, Int32>(repeating: 0)
private var row_starts = InlineArray<641, Int32>(repeating: 0)
private var projection = InlineArray<640, Int32>(repeating: 0)
private var estimate = InlineArray<512, Int32>(repeating: 0)
private var gradient = InlineArray<512, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var frame: Int32 = 0
  while (frame < 18) {
    var row: Int32 = 0
    var used: Int32 = 0
    while (row < 640) {
      row_starts[Int(row)] = used
      var count: Int32 = 2 + (row * 19 + frame * 11) % 7
      var entry: Int32 = 0
      while (entry < count) {
        column_index[Int(used)] = (row * 17 + entry * entry * 23 + frame * 7) % 512
        matrix_entry[Int(used)] = 1 + (row * 13 + entry * 29 + frame) % 11
        used = used + 1
        entry = entry + 1
      }
      projection[Int(row)] = 0
      row = row + 1
    }
    row_starts[Int(640)] = used
    var column: Int32 = 0
    while (column < 512) {
      estimate[Int(column)] = (column * 97 + frame * 19) % 251
      gradient[Int(column)] = 0
      column = column + 1
    }
    var iteration: Int32 = 0
    while (iteration < 24) {
      row = 0
      while (row < 640) {
        var entry: Int32 = row_starts[Int(row)]
        var end_row: Int32 = row_starts[Int(row + 1)]
        var s: Int32 = 0
        while (entry < end_row) {
          column = column_index[Int(entry)]
          s = s + matrix_entry[Int(entry)] * estimate[Int(column)]
          entry = entry + 1
        }
        projection[Int(row)] = s * (1 + row % 5)
        row = row + 1
      }
      row = 0
      while (row < 640) {
        var entry: Int32 = row_starts[Int(row)]
        var end_row: Int32 = row_starts[Int(row + 1)]
        while (entry < end_row) {
          column = column_index[Int(entry)]
          gradient[Int(column)] = gradient[Int(column)] + matrix_entry[Int(entry)] * projection[Int(row)]
          entry = entry + 1
        }
        row = row + 1
      }
      column = 0
      while (column < 512) {
        var corrected: Int32 = gradient[Int(column)] + 97 * estimate[Int(column)]
        estimate[Int(column)] = (corrected / 37 + column * 17) % 251
        gradient[Int(column)] = 0
        column = column + 1
      }
      iteration = iteration + 1
    }
    column = 0
    while (column < 512) {
      digest = mix(digest, estimate[Int(column)])
      column = column + 1
    }
    row = 0
    while (row < 640) {
      digest = mix(digest, projection[Int(row)])
      row = row + 1
    }
    frame = frame + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
