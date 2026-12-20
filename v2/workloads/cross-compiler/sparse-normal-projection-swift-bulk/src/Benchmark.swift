private func mix(_ digest: Int, _ value: Int) -> Int {
    (digest * 31 + value) % 16777213
}

// Applies sparse normal equations with row weights and regularization to successive reconstruction frames.
private var column_index = InlineArray<5120, Int>(repeating: 0)
private var matrix_entry = InlineArray<5120, Int>(repeating: 0)
private var row_starts = InlineArray<641, Int>(repeating: 0)
private var projection = InlineArray<640, Int>(repeating: 0)
private var estimate = InlineArray<512, Int>(repeating: 0)
private var gradient = InlineArray<512, Int>(repeating: 0)
@_cdecl("benchmark")
public func benchmark() -> Int {
  var digest = 17
  var frame = 0
  while (frame < 18) {
    var row = 0
    var used = 0
    while (row < 640) {
      row_starts[row] = used
      var count = 2 + (row * 19 + frame * 11) % 7
      var entry = 0
      while (entry < count) {
        column_index[used] = (row * 17 + entry * entry * 23 + frame * 7) % 512
        matrix_entry[used] = 1 + (row * 13 + entry * 29 + frame) % 11
        used = used + 1
        entry = entry + 1
      }
      projection[row] = 0
      row = row + 1
    }
    row_starts[640] = used
    var column = 0
    while (column < 512) {
      estimate[column] = (column * 97 + frame * 19) % 251
      gradient[column] = 0
      column = column + 1
    }
    var iteration = 0
    while (iteration < 24) {
      row = 0
      while (row < 640) {
        var entry = row_starts[row]
        var end_row = row_starts[row + 1]
        var s = 0
        while (entry < end_row) {
          column = column_index[entry]
          s = s + matrix_entry[entry] * estimate[column]
          entry = entry + 1
        }
        projection[row] = s * (1 + row % 5)
        row = row + 1
      }
      row = 0
      while (row < 640) {
        var entry = row_starts[row]
        var end_row = row_starts[row + 1]
        while (entry < end_row) {
          column = column_index[entry]
          gradient[column] = gradient[column] + matrix_entry[entry] * projection[row]
          entry = entry + 1
        }
        row = row + 1
      }
      column = 0
      while (column < 512) {
        var corrected = gradient[column] + 97 * estimate[column]
        estimate[column] = (corrected / 37 + column * 17) % 251
        gradient[column] = 0
        column = column + 1
      }
      iteration = iteration + 1
    }
    column = 0
    while (column < 512) {
      digest = mix(digest, estimate[column])
      column = column + 1
    }
    row = 0
    while (row < 640) {
      digest = mix(digest, projection[row])
      row = row + 1
    }
    frame = frame + 1
  }
  return digest
}
