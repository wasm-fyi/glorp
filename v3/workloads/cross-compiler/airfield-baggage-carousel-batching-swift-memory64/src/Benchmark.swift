private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Assigns transit baggage to neighboring carousels using bounded lot capacity and inter-terminal exchange.
private var bags = InlineArray<85, Int32>(repeating: 0)
private var exchanges = InlineArray<85, Int32>(repeating: 0)
private var failures = InlineArray<85, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var schedule: Int32 = 0
  while (schedule < 31) {
    var line_id: Int32 = 0
    while (line_id < 85) {
      bags[Int(line_id)] = 0
      exchanges[Int(line_id)] = 0
      failures[Int(line_id)] = 0
      line_id = line_id + 1
    }
    var flight: Int32 = 0
    while (flight < 1910) {
      line_id = (17 * flight + 5 * (flight / 13) + schedule * 11) % 85
      var candidate: Int32 = (line_id + 23) % 85
      var load_size: Int32 = 7 + (flight * 31 + schedule * 13) % 147
      if (bags[Int(line_id)] + load_size > 161 && bags[Int(candidate)] + load_size <= 161) {
        exchanges[Int(line_id)] = exchanges[Int(line_id)] + load_size
        line_id = candidate
      }
      if (bags[Int(line_id)] + load_size > 161) {
        failures[Int(line_id)] = failures[Int(line_id)] + load_size
      } else {
        bags[Int(line_id)] = bags[Int(line_id)] + load_size
      }
      if (flight % 3 == 2) {
        var exit_line: Int32 = (31 * flight + schedule) % 85
        bags[Int(exit_line)] = bags[Int(exit_line)] / 3
      }
      flight = flight + 1
    }
    line_id = 0
    while (line_id < 85) {
      digest = mix(digest, bags[Int(line_id)] + 3 * exchanges[Int(line_id)] + 11 * failures[Int(line_id)])
      line_id = line_id + 1
    }
    schedule = schedule + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
