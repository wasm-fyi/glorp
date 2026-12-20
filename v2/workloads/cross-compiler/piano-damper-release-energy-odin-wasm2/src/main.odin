package main

amplitude: [88]i32
target_amp: [88]i32
release_tick: [88]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Tracks string envelope decay and sympathetically coupled dampers through repeated pedal changes.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  performance: i32 = 0
  for (performance < 45) {
    amplitude = {}
    release_tick = {}
    note: i32 = 0
    tick: i32 = 0
    for (tick < 240) {
      attack: i32 = (17 * tick + 11 * performance) % 88
      amplitude[attack] = 370 + (19 * tick + 17 * performance) % 600
      release_tick[attack] = tick + 3 + tick % 17
      pedal: i32 = (tick / 7 + performance) % 5
      note = 0
      for (note < 88) {
        level: i32 = amplitude[note]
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
      envelope: i32 = 0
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
