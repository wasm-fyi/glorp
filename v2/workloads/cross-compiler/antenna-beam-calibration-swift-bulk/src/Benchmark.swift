@_extern(c, "clear_words")
private func bulkClear(_ output: UnsafeMutableRawPointer, _ count: Int)

private func mix(_ digest: Int, _ value: Int) -> Int {
    (digest * 31 + value) % 16777213
}

// Solves twenty diagonally dominant calibration systems with fixed-point Gauss-Seidel sweeps and residual checks.
private var estimate = InlineArray<288, Int>(repeating: 0)
private var target_signal = InlineArray<288, Int>(repeating: 0)
private var diagonal = InlineArray<288, Int>(repeating: 0)
@_cdecl("benchmark")
public func benchmark() -> Int {
  var digest = 17
  var sweep_group = 0
  while (sweep_group < 20) {
    var cell = 0
    // Initialize contiguous working buffers before processing the records.
    if 288 > 0 {
      precondition(288 <= 288)
      withUnsafeMutablePointer(to: &estimate) { target in
        bulkClear(UnsafeMutableRawPointer(target), 288)
      }
    }
    while (cell < 288) {
      target_signal[cell] = 900 + (cell * 193 + (cell / 19) * 37 + sweep_group * 79) % 2800
      diagonal[cell] = 15 + (cell * 11 + sweep_group) % 8
      cell = cell + 1
    }
    var pass_id = 0
    while (pass_id < 40) {
      cell = 0
      while (cell < 288) {
        var residual = 32 * target_signal[cell]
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
        var coefficient = diagonal[cell]
        estimate[cell] = residual / coefficient
        cell = cell + 1
      }
      pass_id = pass_id + 1
    }
    cell = 0
    while (cell < 288) {
      var residual = 32 * target_signal[cell]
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
