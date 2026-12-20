private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Tracks string envelope decay and sympathetically coupled dampers through repeated pedal changes.
private var amplitude = InlineArray<88, Int32>(repeating: 0)
private var target_amp = InlineArray<88, Int32>(repeating: 0)
private var release_tick = InlineArray<88, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var performance: Int32 = 0
  while (performance < 45) {
    var note: Int32 = 0
    while (note < 88) {
      amplitude[Int(note)] = 0
      release_tick[Int(note)] = 0
      note = note + 1
    }
    var tick: Int32 = 0
    while (tick < 240) {
      var attack: Int32 = (17 * tick + 11 * performance) % 88
      amplitude[Int(attack)] = 370 + (19 * tick + 17 * performance) % 600
      release_tick[Int(attack)] = tick + 3 + tick % 17
      var pedal: Int32 = (tick / 7 + performance) % 5
      note = 0
      while (note < 88) {
        var level: Int32 = amplitude[Int(note)]
        if (tick >= release_tick[Int(note)]) {
          level = level * (7 + pedal) / 13
        } else {
          level = level * 17 / 19
        }
        if (note >= 12 && pedal >= 3) {
          level = level + amplitude[Int(note - 12)] / 19
        }
        target_amp[Int(note)] = level
        note = note + 1
      }
      note = 0
      var envelope: Int32 = 0
      while (note < 88) {
        amplitude[Int(note)] = target_amp[Int(note)]
        envelope = envelope + amplitude[Int(note)] * (1 + note % 7)
        note = note + 1
      }
      if (tick % 6 == 5) {
        digest = mix(digest, envelope)
      }
      tick = tick + 1
    }
    performance = performance + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
