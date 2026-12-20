proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var column_index: array[5120, int32]
var matrix_entry: array[5120, int32]
var row_starts: array[641, int32]
var projection: array[640, int32]
var estimate: array[512, int32]
var gradient: array[512, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Applies sparse normal equations with row weights and regularization to successive reconstruction frames.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var frame: int32 = 0
  while (frame < 18):
    var row: int32 = 0
    var used: int32 = 0
    while (row < 640):
      row_starts[row] = used
      var count: int32 = 2 + (row * 19 + frame * 11) mod 7
      var entry: int32 = 0
      while (entry < count):
        column_index[used] = (row * 17 + entry * entry * 23 + frame * 7) mod 512
        matrix_entry[used] = 1 + (row * 13 + entry * 29 + frame) mod 11
        used = used + 1
        entry = entry + 1
      projection[row] = 0
      row = row + 1
    row_starts[640] = used
    glorpBulkFill(addr gradient[0], 0, csize_t(512 * 4))
    var column: int32 = 0
    while (column < 512):
      estimate[column] = (column * 97 + frame * 19) mod 251
      column = column + 1
    var iteration: int32 = 0
    while (iteration < 24):
      row = 0
      while (row < 640):
        var entry: int32 = row_starts[row]
        var end_row: int32 = row_starts[row + 1]
        var s: int32 = 0
        while (entry < end_row):
          column = column_index[entry]
          s = s + matrix_entry[entry] * estimate[column]
          entry = entry + 1
        projection[row] = s * (1 + row mod 5)
        row = row + 1
      row = 0
      while (row < 640):
        var entry: int32 = row_starts[row]
        var end_row: int32 = row_starts[row + 1]
        while (entry < end_row):
          column = column_index[entry]
          gradient[column] = gradient[column] + matrix_entry[entry] * projection[row]
          entry = entry + 1
        row = row + 1
      column = 0
      while (column < 512):
        var corrected: int32 = gradient[column] + 97 * estimate[column]
        estimate[column] = (corrected div 37 + column * 17) mod 251
        gradient[column] = 0
        column = column + 1
      iteration = iteration + 1
    column = 0
    while (column < 512):
      digest = mix(digest, estimate[column])
      column = column + 1
    row = 0
    while (row < 640):
      digest = mix(digest, projection[row])
      row = row + 1
    frame = frame + 1
  return digest
