private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Solves hot water delivery and return temperatures across a district ring with weather driven withdrawal.
private var supply = InlineArray<192, Int32>(repeating: 0)
private var return_water = InlineArray<192, Int32>(repeating: 0)
private var demand = InlineArray<192, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var weather: Int32 = 0
  while (weather < 30) {
    var node: Int32 = 0
    while (node < 192) {
      supply[Int(node)] = 0
      return_water[Int(node)] = 0
      node = node + 1
    }
    node = 0
    while (node < 192) {
      supply[Int(node)] = 520 + (13 * node + 31 * weather) % 270
      demand[Int(node)] = 8 + (11 * node + 5 * (weather / 3)) % 83
      node = node + 1
    }
    var sweep: Int32 = 0
    while (sweep < 22) {
      node = 0
      while (node < 192) {
        var inlet: Int32 = supply[Int((node + 191) % 192)]
        var outlet: Int32 = (3 * supply[Int(node)] + inlet + 4 * (780 - demand[Int(node)])) / 8
        return_water[Int(node)] = (3 * outlet + return_water[Int((node + 1) % 192)]) / 4
        supply[Int(node)] = outlet
        node = node + 1
      }
      sweep = sweep + 1
    }
    node = 0
    while (node < 192) {
      digest = mix(digest, supply[Int(node)] - return_water[Int(node)] + 900)
      node = node + 1
    }
    weather = weather + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
