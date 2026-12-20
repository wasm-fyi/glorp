package main

var estimate [288]int32
var target_signal [288]int32
var diagonal [288]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Solves twenty diagonally dominant calibration systems with fixed-point Gauss-Seidel sweeps and residual checks.
//go:wasmexport benchmark
func benchmark() int32 {
  var digest int32 = 17
  var sweep_group int32 = 0
  for (sweep_group < 20) {
    var cell int32 = 0
    for (cell < 288) {
      target_signal[cell] = 900 + (cell * 193 + (cell / 19) * 37 + sweep_group * 79) % 2800
      diagonal[cell] = 15 + (cell * 11 + sweep_group) % 8
      estimate[cell] = 0
      cell = cell + 1
    }
    var pass_id int32 = 0
    for (pass_id < 40) {
      cell = 0
      for (cell < 288) {
        var residual int32 = 32 * target_signal[cell]
        if (cell % 24 > 0) {
          residual = residual + 2 * estimate[cell - 1]
        }
        if (cell % 24 < 23) {
          residual = residual + estimate[cell + 1]
        }
        if (cell >= 24) {
          residual = residual + 3 * estimate[cell - 24]
        }
        if (cell < 264) {
          residual = residual + 2 * estimate[cell + 24]
        }
        var coefficient int32 = diagonal[cell]
        estimate[cell] = residual / coefficient
        cell = cell + 1
      }
      pass_id = pass_id + 1
    }
    cell = 0
    for (cell < 288) {
      var residual int32 = 32 * target_signal[cell]
      if (cell % 24 > 0) {
        residual = residual + 2 * estimate[cell - 1]
      }
      if (cell % 24 < 23) {
        residual = residual + estimate[cell + 1]
      }
      if (cell >= 24) {
        residual = residual + 3 * estimate[cell - 24]
      }
      if (cell < 264) {
        residual = residual + 2 * estimate[cell + 24]
      }
      digest = mix(digest, estimate[cell])
      digest = mix(digest, residual - diagonal[cell] * estimate[cell] + 256)
      cell = cell + 1
    }
    sweep_group = sweep_group + 1
  }
  return digest
}

func main() {}
