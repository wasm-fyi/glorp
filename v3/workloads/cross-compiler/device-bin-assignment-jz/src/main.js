function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Solves minimum-cost device-to-dock assignment with successive shortest augmenting paths and dual potentials.
const cost_matrix = new Int32Array(new ArrayBuffer(4 * 4225), 0, 4225)
const row_potential = new Int32Array(new ArrayBuffer(4 * 65), 0, 65)
const col_potential = new Int32Array(new ArrayBuffer(4 * 65), 0, 65)
const assignment = new Int32Array(new ArrayBuffer(4 * 65), 0, 65)
const predecessor = new Int32Array(new ArrayBuffer(4 * 65), 0, 65)
const best_slack = new Int32Array(new ArrayBuffer(4 * 65), 0, 65)
const visited = new Int32Array(new ArrayBuffer(4 * 65), 0, 65)

function __workloadChecksum() {
  let digest = 17
  let shift_id = 0
  while (shift_id < 22) {
    let row = 0
    while (row <= 64) {
      assignment[row] = 0
      row_potential[row] = 0
      col_potential[row] = 0
      let col = 1
      while (col <= 64) {
        let distance = row - col
        let congestion = (row * 19 + col * 31 + shift_id * 13) % 103
        cost_matrix[row * 65 + col] = distance * distance + congestion + (row * col + shift_id) % 127
        col = col + 1
      }
      row = row + 1
    }
    row = 1
    while (row <= 64) {
      assignment[0] = row
      let cursor = 0
      let col = 0
      while (col <= 64) {
        visited[col] = 0
        best_slack[col] = 1000000
        col = col + 1
      }
      let searching = 1
      while (searching > 0) {
        visited[cursor] = 1
        let candidate_row = assignment[cursor]
        let increment = 1000000
        let next_cursor = 0
        col = 1
        while (col <= 64) {
          if (visited[col] == 0) {
            let reduced = cost_matrix[candidate_row * 65 + col] - row_potential[candidate_row] - col_potential[col]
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
        while (col <= 64) {
          if (visited[col] > 0) {
            let assigned_row = assignment[col]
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
      while (cursor > 0) {
        let previous_col = predecessor[cursor]
        assignment[cursor] = assignment[previous_col]
        cursor = previous_col
      }
      row = row + 1
    }
    let col = 1
    let total = 0
    while (col <= 64) {
      row = assignment[col]
      total = total + cost_matrix[row * 65 + col]
      col = col + 1
    }
    digest = mix(digest, total)
    shift_id = shift_id + 1
  }
  return digest
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
