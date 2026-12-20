package main

var amplitude [88]int32
var target_amp [88]int32
var release_tick [88]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Tracks string envelope decay and sympathetically coupled dampers through repeated pedal changes.
//go:wasmexport benchmark
func benchmark() int32 {
  var digest int32 = 17
  var performance int32 = 0
  for (performance < 45) {
    clear(amplitude[:])
    clear(release_tick[:])
    var note int32 = 0
    var tick int32 = 0
    for (tick < 240) {
      var attack int32 = (17 * tick + 11 * performance) % 88
      amplitude[attack] = 370 + (19 * tick + 17 * performance) % 600
      release_tick[attack] = tick + 3 + tick % 17
      var pedal int32 = (tick / 7 + performance) % 5
      note = 0
      for (note < 88) {
        var level int32 = amplitude[note]
        if (tick >= release_tick[note]) {
          level = level * (7 + pedal) / 13
        } else {
          level = level * 17 / 19
        }
        if (note >= 12 && pedal >= 3) {
          level = level + amplitude[note - 12] / 19
        }
        target_amp[note] = level
        note = note + 1
      }
      note = 0
      var envelope int32 = 0
      for (note < 88) {
        amplitude[note] = target_amp[note]
        envelope = envelope + amplitude[note] * (1 + note % 7)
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

func main() {}
