package main

var column_index [5120]int32
var matrix_entry [5120]int32
var row_starts [641]int32
var projection [640]int32
var estimate [512]int32
var gradient [512]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Applies sparse normal equations with row weights and regularization to successive reconstruction frames.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var frame int32 = 0
  for (frame < 18) {
    var row int32 = 0
    var used int32 = 0
    for (row < 640) {
      row_starts[row] = used
      var count int32 = 2 + (row * 19 + frame * 11) % 7
      var entry int32 = 0
      for (entry < count) {
        column_index[used] = (row * 17 + entry * entry * 23 + frame * 7) % 512
        matrix_entry[used] = 1 + (row * 13 + entry * 29 + frame) % 11
        used = used + 1
        entry = entry + 1
      }
      projection[row] = 0
      row = row + 1
    }
    row_starts[640] = used
    var column int32 = 0
    for (column < 512) {
      estimate[column] = (column * 97 + frame * 19) % 251
      gradient[column] = 0
      column = column + 1
    }
    var iteration int32 = 0
    for (iteration < 24) {
      row = 0
      for (row < 640) {
        var entry int32 = row_starts[row]
        var end_row int32 = row_starts[row + 1]
        var s int32 = 0
        for (entry < end_row) {
          column = column_index[entry]
          s = s + matrix_entry[entry] * estimate[column]
          entry = entry + 1
        }
        projection[row] = s * (1 + row % 5)
        row = row + 1
      }
      row = 0
      for (row < 640) {
        var entry int32 = row_starts[row]
        var end_row int32 = row_starts[row + 1]
        for (entry < end_row) {
          column = column_index[entry]
          gradient[column] = gradient[column] + matrix_entry[entry] * projection[row]
          entry = entry + 1
        }
        row = row + 1
      }
      column = 0
      for (column < 512) {
        var corrected int32 = gradient[column] + 97 * estimate[column]
        estimate[column] = (corrected / 37 + column * 17) % 251
        gradient[column] = 0
        column = column + 1
      }
      iteration = iteration + 1
    }
    column = 0
    for (column < 512) {
      digest = mix(digest, estimate[column])
      column = column + 1
    }
    row = 0
    for (row < 640) {
      digest = mix(digest, projection[row])
      row = row + 1
    }
    frame = frame + 1
  }
  return digest
}

func main() {}
