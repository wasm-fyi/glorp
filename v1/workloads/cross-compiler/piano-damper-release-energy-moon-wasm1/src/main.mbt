// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Tracks string envelope decay and sympathetically coupled dampers through repeated pedal changes.
///|
pub fn benchmark() -> Int {
  let amplitude : FixedArray[Int] = FixedArray::make(88, 0)
  let target_amp : FixedArray[Int] = FixedArray::make(88, 0)
  let release_tick : FixedArray[Int] = FixedArray::make(88, 0)
  let mut digest = 17
  let mut performance = 0
  while (performance < 45) {
    let mut note = 0
    while (note < 88) {
      amplitude[note] = 0
      release_tick[note] = 0
      note = note + 1
    }
    let mut tick = 0
    while (tick < 240) {
      let attack = (17 * tick + 11 * performance) % 88
      amplitude[attack] = 370 + (19 * tick + 17 * performance) % 600
      release_tick[attack] = tick + 3 + tick % 17
      let pedal = (tick / 7 + performance) % 5
      note = 0
      while (note < 88) {
        let mut level = amplitude[note]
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
      let mut envelope = 0
      while (note < 88) {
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
