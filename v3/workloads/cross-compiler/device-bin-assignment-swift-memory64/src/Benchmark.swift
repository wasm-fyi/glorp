private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Solves minimum-cost device-to-dock assignment with successive shortest augmenting paths and dual potentials.
private var cost_matrix = InlineArray<4225, Int32>(repeating: 0)
private var row_potential = InlineArray<65, Int32>(repeating: 0)
private var col_potential = InlineArray<65, Int32>(repeating: 0)
private var assignment = InlineArray<65, Int32>(repeating: 0)
private var predecessor = InlineArray<65, Int32>(repeating: 0)
private var best_slack = InlineArray<65, Int32>(repeating: 0)
private var visited = InlineArray<65, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var shift_id: Int32 = 0
  while (shift_id < 22) {
    var row: Int32 = 0
    while (row <= 64) {
      assignment[Int(row)] = 0
      row_potential[Int(row)] = 0
      col_potential[Int(row)] = 0
      var col: Int32 = 1
      while (col <= 64) {
        var distance: Int32 = row - col
        var congestion: Int32 = (row * 19 + col * 31 + shift_id * 13) % 103
        cost_matrix[Int(row * 65 + col)] = distance * distance + congestion + (row * col + shift_id) % 127
        col = col + 1
      }
      row = row + 1
    }
    row = 1
    while (row <= 64) {
      assignment[Int(0)] = row
      var cursor: Int32 = 0
      var col: Int32 = 0
      while (col <= 64) {
        visited[Int(col)] = 0
        best_slack[Int(col)] = 1000000
        col = col + 1
      }
      var searching: Int32 = 1
      while (searching > 0) {
        visited[Int(cursor)] = 1
        var candidate_row: Int32 = assignment[Int(cursor)]
        var increment: Int32 = 1000000
        var next_cursor: Int32 = 0
        col = 1
        while (col <= 64) {
          if (visited[Int(col)] == 0) {
            var reduced: Int32 = cost_matrix[Int(candidate_row * 65 + col)] - row_potential[Int(candidate_row)] - col_potential[Int(col)]
            if (reduced < best_slack[Int(col)]) {
              best_slack[Int(col)] = reduced
              predecessor[Int(col)] = cursor
            }
            if (best_slack[Int(col)] < increment) {
              increment = best_slack[Int(col)]
              next_cursor = col
            }
          }
          col = col + 1
        }
        col = 0
        while (col <= 64) {
          if (visited[Int(col)] > 0) {
            var assigned_row: Int32 = assignment[Int(col)]
            row_potential[Int(assigned_row)] = row_potential[Int(assigned_row)] + increment
            col_potential[Int(col)] = col_potential[Int(col)] - increment
          } else {
            best_slack[Int(col)] = best_slack[Int(col)] - increment
          }
          col = col + 1
        }
        cursor = next_cursor
        if (assignment[Int(cursor)] == 0) {
          searching = 0
        }
      }
      while (cursor > 0) {
        var previous_col: Int32 = predecessor[Int(cursor)]
        assignment[Int(cursor)] = assignment[Int(previous_col)]
        cursor = previous_col
      }
      row = row + 1
    }
    var col: Int32 = 1
    var total: Int32 = 0
    while (col <= 64) {
      row = assignment[Int(col)]
      total = total + cost_matrix[Int(row * 65 + col)]
      col = col + 1
    }
    digest = mix(digest, total)
    shift_id = shift_id + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
