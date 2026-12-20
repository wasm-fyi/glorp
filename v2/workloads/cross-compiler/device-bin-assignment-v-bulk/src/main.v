module main

__global (
    cost_matrix []int
    row_potential []int
    col_potential []int
    assignment []int
    predecessor []int
    best_slack []int
    visited []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Solves minimum-cost device-to-dock assignment with successive shortest augmenting paths and dual potentials.
@[export: 'benchmark']
fn benchmark() int {
    if cost_matrix.len == 0 {
        cost_matrix = []int{len: 4225, init: 0}
    }
    if row_potential.len == 0 {
        row_potential = []int{len: 65, init: 0}
    }
    if col_potential.len == 0 {
        col_potential = []int{len: 65, init: 0}
    }
    if assignment.len == 0 {
        assignment = []int{len: 65, init: 0}
    }
    if predecessor.len == 0 {
        predecessor = []int{len: 65, init: 0}
    }
    if best_slack.len == 0 {
        best_slack = []int{len: 65, init: 0}
    }
    if visited.len == 0 {
        visited = []int{len: 65, init: 0}
    }
  mut digest := 17
  mut shift_id := 0
  for shift_id < 22 {
    mut row := 0
    for row <= 64 {
      assignment[row] = 0
      row_potential[row] = 0
      col_potential[row] = 0
      mut col := 1
      for col <= 64 {
        mut distance := row - col
        mut congestion := (row * 19 + col * 31 + shift_id * 13) % 103
        cost_matrix[row * 65 + col] = distance * distance + congestion + (row * col + shift_id) % 127
        col = col + 1
      }
      row = row + 1
    }
    row = 1
    for row <= 64 {
      assignment[0] = row
      mut cursor := 0
      mut col := 0
      for col <= 64 {
        visited[col] = 0
        best_slack[col] = 1000000
        col = col + 1
      }
      mut searching := 1
      for searching > 0 {
        visited[cursor] = 1
        mut candidate_row := assignment[cursor]
        mut increment := 1000000
        mut next_cursor := 0
        col = 1
        for col <= 64 {
          if visited[col] == 0 {
            mut reduced := cost_matrix[candidate_row * 65 + col] - row_potential[candidate_row] - col_potential[col]
            if reduced < best_slack[col] {
              best_slack[col] = reduced
              predecessor[col] = cursor
            }
            if best_slack[col] < increment {
              increment = best_slack[col]
              next_cursor = col
            }
          }
          col = col + 1
        }
        col = 0
        for col <= 64 {
          if visited[col] > 0 {
            mut assigned_row := assignment[col]
            row_potential[assigned_row] = row_potential[assigned_row] + increment
            col_potential[col] = col_potential[col] - increment
          } else {
            best_slack[col] = best_slack[col] - increment
          }
          col = col + 1
        }
        cursor = next_cursor
        if assignment[cursor] == 0 {
          searching = 0
        }
      }
      for cursor > 0 {
        mut previous_col := predecessor[cursor]
        assignment[cursor] = assignment[previous_col]
        cursor = previous_col
      }
      row = row + 1
    }
    mut col := 1
    mut total := 0
    for col <= 64 {
      row = assignment[col]
      total = total + cost_matrix[row * 65 + col]
      col = col + 1
    }
    digest = mix(digest, total)
    shift_id = shift_id + 1
  }
  return digest
}
