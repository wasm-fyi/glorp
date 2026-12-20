package main

cost_matrix: [4225]i32
row_potential: [65]i32
col_potential: [65]i32
assignment: [65]i32
predecessor: [65]i32
best_slack: [65]i32
visited: [65]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Solves minimum-cost device-to-dock assignment with successive shortest augmenting paths and dual potentials.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  shift_id: i32 = 0
  for (shift_id < 22) {
    row: i32 = 0
    for (row <= 64) {
      assignment[row] = 0
      row_potential[row] = 0
      col_potential[row] = 0
      col: i32 = 1
      for (col <= 64) {
        distance: i32 = row - col
        congestion: i32 = (row * 19 + col * 31 + shift_id * 13) % 103
        cost_matrix[row * 65 + col] = distance * distance + congestion + (row * col + shift_id) % 127
        col = col + 1
      }
      row = row + 1
    }
    row = 1
    for (row <= 64) {
      assignment[0] = row
      cursor: i32 = 0
      col: i32 = 0
      for (col <= 64) {
        visited[col] = 0
        best_slack[col] = 1000000
        col = col + 1
      }
      searching: i32 = 1
      for (searching > 0) {
        visited[cursor] = 1
        candidate_row: i32 = assignment[cursor]
        increment: i32 = 1000000
        next_cursor: i32 = 0
        col = 1
        for (col <= 64) {
          if (visited[col] == 0) {
            reduced: i32 = cost_matrix[candidate_row * 65 + col] - row_potential[candidate_row] - col_potential[col]
            if (reduced < best_slack[col]) {
              best_slack[col] = reduced
              predecessor[col] = cursor
            }
            if (best_slack[col] < increment) {
              increment = best_slack[col]
              next_cursor = col
            }
          }
          col = col + 1
        }
        col = 0
        for (col <= 64) {
          if (visited[col] > 0) {
            assigned_row: i32 = assignment[col]
            row_potential[assigned_row] = row_potential[assigned_row] + increment
            col_potential[col] = col_potential[col] - increment
          } else {
            best_slack[col] = best_slack[col] - increment
          }
          col = col + 1
        }
        cursor = next_cursor
        if (assignment[cursor] == 0) {
          searching = 0
        }
      }
      for (cursor > 0) {
        previous_col: i32 = predecessor[cursor]
        assignment[cursor] = assignment[previous_col]
        cursor = previous_col
      }
      row = row + 1
    }
    col: i32 = 1
    total: i32 = 0
    for (col <= 64) {
      row = assignment[col]
      total = total + cost_matrix[row * 65 + col]
      col = col + 1
    }
    digest = mix(digest, total)
    shift_id = shift_id + 1
  }
  return digest
}
