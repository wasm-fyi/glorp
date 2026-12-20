proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var estimate: array[288, int32]
var target_signal: array[288, int32]
var diagonal: array[288, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Solves twenty diagonally dominant calibration systems with fixed-point Gauss-Seidel sweeps and residual checks.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var sweep_group: int32 = 0
  while (sweep_group < 20):
    glorpBulkFill(addr estimate[0], 0, csize_t(288 * 4))
    var cell: int32 = 0
    while (cell < 288):
      target_signal[cell] = 900 + (cell * 193 + (cell div 19) * 37 + sweep_group * 79) mod 2800
      diagonal[cell] = 15 + (cell * 11 + sweep_group) mod 8
      cell = cell + 1
    var pass_id: int32 = 0
    while (pass_id < 40):
      cell = 0
      while (cell < 288):
        var residual: int32 = 32 * target_signal[cell]
        if (cell mod 24 > 0):
          residual = residual + 2 * estimate[cell - 1]
        if (cell mod 24 < 23):
          residual = residual + estimate[cell + 1]
        if (cell >= 24):
          residual = residual + 3 * estimate[cell - 24]
        if (cell < 264):
          residual = residual + 2 * estimate[cell + 24]
        var coefficient: int32 = diagonal[cell]
        estimate[cell] = residual div coefficient
        cell = cell + 1
      pass_id = pass_id + 1
    cell = 0
    while (cell < 288):
      var residual: int32 = 32 * target_signal[cell]
      if (cell mod 24 > 0):
        residual = residual + 2 * estimate[cell - 1]
      if (cell mod 24 < 23):
        residual = residual + estimate[cell + 1]
      if (cell >= 24):
        residual = residual + 3 * estimate[cell - 24]
      if (cell < 264):
        residual = residual + 2 * estimate[cell + 24]
      digest = mix(digest, estimate[cell])
      digest = mix(digest, residual - diagonal[cell] * estimate[cell] + 256)
      cell = cell + 1
    sweep_group = sweep_group + 1
  return digest
