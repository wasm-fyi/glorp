module main

__global (
    column_index []int
    matrix_entry []int
    row_starts []int
    projection []int
    estimate []int
    gradient []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Applies sparse normal equations with row weights and regularization to successive reconstruction frames.
@[export: 'benchmark']
fn benchmark() int {
    if column_index.len == 0 {
        column_index = []int{len: 5120, init: 0}
    }
    if matrix_entry.len == 0 {
        matrix_entry = []int{len: 5120, init: 0}
    }
    if row_starts.len == 0 {
        row_starts = []int{len: 641, init: 0}
    }
    if projection.len == 0 {
        projection = []int{len: 640, init: 0}
    }
    if estimate.len == 0 {
        estimate = []int{len: 512, init: 0}
    }
    if gradient.len == 0 {
        gradient = []int{len: 512, init: 0}
    }
  mut digest := 17
  mut frame := 0
  for frame < 18 {
    mut row := 0
    mut used := 0
    for row < 640 {
      row_starts[row] = used
      mut count := 2 + (row * 19 + frame * 11) % 7
      mut entry := 0
      for entry < count {
        column_index[used] = (row * 17 + entry * entry * 23 + frame * 7) % 512
        matrix_entry[used] = 1 + (row * 13 + entry * 29 + frame) % 11
        used = used + 1
        entry = entry + 1
      }
      projection[row] = 0
      row = row + 1
    }
    row_starts[640] = used
    mut column := 0
    for column < 512 {
      estimate[column] = (column * 97 + frame * 19) % 251
      gradient[column] = 0
      column = column + 1
    }
    mut iteration := 0
    for iteration < 24 {
      row = 0
      for row < 640 {
        mut entry := row_starts[row]
        mut end_row := row_starts[row + 1]
        mut s := 0
        for entry < end_row {
          column = column_index[entry]
          s = s + matrix_entry[entry] * estimate[column]
          entry = entry + 1
        }
        projection[row] = s * (1 + row % 5)
        row = row + 1
      }
      row = 0
      for row < 640 {
        mut entry := row_starts[row]
        mut end_row := row_starts[row + 1]
        for entry < end_row {
          column = column_index[entry]
          gradient[column] = gradient[column] + matrix_entry[entry] * projection[row]
          entry = entry + 1
        }
        row = row + 1
      }
      column = 0
      for column < 512 {
        mut corrected := gradient[column] + 97 * estimate[column]
        estimate[column] = (corrected / 37 + column * 17) % 251
        gradient[column] = 0
        column = column + 1
      }
      iteration = iteration + 1
    }
    column = 0
    for column < 512 {
      digest = mix(digest, estimate[column])
      column = column + 1
    }
    row = 0
    for row < 640 {
      digest = mix(digest, projection[row])
      row = row + 1
    }
    frame = frame + 1
  }
  return digest
}
