private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Solves twenty diagonally dominant calibration systems with fixed-point Gauss-Seidel sweeps and residual checks.
private var estimate = InlineArray<288, Int32>(repeating: 0)
private var target_signal = InlineArray<288, Int32>(repeating: 0)
private var diagonal = InlineArray<288, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var sweep_group: Int32 = 0
  while (sweep_group < 20) {
    var cell: Int32 = 0
    while (cell < 288) {
      target_signal[Int(cell)] = 900 + (cell * 193 + (cell / 19) * 37 + sweep_group * 79) % 2800
      diagonal[Int(cell)] = 15 + (cell * 11 + sweep_group) % 8
      estimate[Int(cell)] = 0
      cell = cell + 1
    }
    var pass_id: Int32 = 0
    while (pass_id < 40) {
      cell = 0
      while (cell < 288) {
        var residual: Int32 = 32 * target_signal[Int(cell)]
        if (cell % 24 > 0) {
          residual = residual + 2 * estimate[Int(cell - 1)]
        }
        if (cell % 24 < 23) {
          residual = residual + estimate[Int(cell + 1)]
        }
        if (cell >= 24) {
          residual = residual + 3 * estimate[Int(cell - 24)]
        }
        if (cell < 264) {
          residual = residual + 2 * estimate[Int(cell + 24)]
        }
        var coefficient: Int32 = diagonal[Int(cell)]
        estimate[Int(cell)] = residual / coefficient
        cell = cell + 1
      }
      pass_id = pass_id + 1
    }
    cell = 0
    while (cell < 288) {
      var residual: Int32 = 32 * target_signal[Int(cell)]
      if (cell % 24 > 0) {
        residual = residual + 2 * estimate[Int(cell - 1)]
      }
      if (cell % 24 < 23) {
        residual = residual + estimate[Int(cell + 1)]
      }
      if (cell >= 24) {
        residual = residual + 3 * estimate[Int(cell - 24)]
      }
      if (cell < 264) {
        residual = residual + 2 * estimate[Int(cell + 24)]
      }
      digest = mix(digest, estimate[Int(cell)])
      digest = mix(digest, residual - diagonal[Int(cell)] * estimate[Int(cell)] + 256)
      cell = cell + 1
    }
    sweep_group = sweep_group + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
