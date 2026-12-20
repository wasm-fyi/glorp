package main

var cost_matrix [4225]int32
var row_potential [65]int32
var col_potential [65]int32
var assignment [65]int32
var predecessor [65]int32
var best_slack [65]int32
var visited [65]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Solves minimum-cost device-to-dock assignment with successive shortest augmenting paths and dual potentials.
//go:wasmexport benchmark
func benchmark() int32 {
  var digest int32 = 17
  var shift_id int32 = 0
  for (shift_id < 22) {
    var row int32 = 0
    for (row <= 64) {
      assignment[row] = 0
      row_potential[row] = 0
      col_potential[row] = 0
      var col int32 = 1
      for (col <= 64) {
        var distance int32 = row - col
        var congestion int32 = (row * 19 + col * 31 + shift_id * 13) % 103
        cost_matrix[row * 65 + col] = distance * distance + congestion + (row * col + shift_id) % 127
        col = col + 1
      }
      row = row + 1
    }
    row = 1
    for (row <= 64) {
      assignment[0] = row
      var cursor int32 = 0
      var col int32 = 0
      for (col <= 64) {
        visited[col] = 0
        best_slack[col] = 1000000
        col = col + 1
      }
      var searching int32 = 1
      for (searching > 0) {
        visited[cursor] = 1
        var candidate_row int32 = assignment[cursor]
        var increment int32 = 1000000
        var next_cursor int32 = 0
        col = 1
        for (col <= 64) {
          if (visited[col] == 0) {
            var reduced int32 = cost_matrix[candidate_row * 65 + col] - row_potential[candidate_row] - col_potential[col]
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
            var assigned_row int32 = assignment[col]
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
        var previous_col int32 = predecessor[cursor]
        assignment[cursor] = assignment[previous_col]
        cursor = previous_col
      }
      row = row + 1
    }
    var col int32 = 1
    var total int32 = 0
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

func main() {}
