private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Advances a two-material heat exchanger with a conservative stencil, inlet conditions and buffered time steps.
private var temperatures = InlineArray<2304, Int32>(repeating: 0)
private var next_temperature = InlineArray<2304, Int32>(repeating: 0)
private var conductivity = InlineArray<2304, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var experiment: Int32 = 0
  while (experiment < 18) {
    var cell: Int32 = 0
    while (cell < 2304) {
      var x: Int32 = cell % 48
      var y: Int32 = cell / 48
      temperatures[Int(cell)] = 1150 + (x * 19 + y * 31 + experiment * 37) % 630
      conductivity[Int(cell)] = 1 + ((x / 7) * (y / 5) + experiment) % 4
      cell = cell + 1
    }
    var tick: Int32 = 0
    while (tick < 32) {
      cell = 0
      while (cell < 2304) {
        var x: Int32 = cell % 48
        var y: Int32 = cell / 48
        var here: Int32 = temperatures[Int(cell)]
        var update: Int32 = 0
        if (x > 0) {
          var conduct: Int32 = conductivity[Int(cell)] + conductivity[Int(cell - 1)]
          update = update + conduct * (temperatures[Int(cell - 1)] - here)
        } else {
          update = update + 3 * (500 - here)
        }
        if (x < 47) {
          var conduct: Int32 = conductivity[Int(cell)] + conductivity[Int(cell + 1)]
          update = update + conduct * (temperatures[Int(cell + 1)] - here)
        } else {
          update = update + 3 * (800 - here)
        }
        if (y > 0) {
          var conduct: Int32 = conductivity[Int(cell)] + conductivity[Int(cell - 48)]
          update = update + conduct * (temperatures[Int(cell - 48)] - here)
        } else {
          update = update + 2 * (3200 + (tick * experiment + x * 31) % 440 - here)
        }
        if (y < 47) {
          var conduct: Int32 = conductivity[Int(cell)] + conductivity[Int(cell + 48)]
          update = update + conduct * (temperatures[Int(cell + 48)] - here)
        } else {
          update = update + 2 * (2940 + (x * experiment + tick * 17) % 390 - here)
        }
        next_temperature[Int(cell)] = here + update / 40
        cell = cell + 1
      }
      cell = 0
      while (cell < 2304) {
        temperatures[Int(cell)] = next_temperature[Int(cell)]
        cell = cell + 1
      }
      tick = tick + 1
    }
    cell = 0
    while (cell < 2304) {
      digest = mix(digest, temperatures[Int(cell)])
      cell = cell + 1
    }
    experiment = experiment + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
