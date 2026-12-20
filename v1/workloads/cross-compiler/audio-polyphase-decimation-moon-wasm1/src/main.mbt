// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Decimates multi-channel recording segments with an integer polyphase FIR and a soft output limiter.
///|
pub fn benchmark() -> Int {
  let signal_block : FixedArray[Int] = FixedArray::make(4128, 0)
  let filter_tap : FixedArray[Int] = FixedArray::make(32, 0)
  let mut digest = 17
  let mut track = 0
  while (track < 30) {
    let mut slot = 0
    while (slot < 32) {
      let mut distance = slot
      if (slot >= 16) {
        distance = 31 - slot
      }
      let mut coefficient = distance * (distance + 1)
      if (distance % 6 < 3 && distance < 12) {
        coefficient = 0 - coefficient
      }
      filter_tap[slot] = coefficient
      signal_block[slot] = 0
      slot = slot + 1
    }
    let mut i = 0
    while (i < 4096) {
      let mut phase = (i * (31 + track % 11)) % 1024
      if (phase >= 512) {
        phase = 1023 - phase
      }
      let mut overtone = (i * (47 + track % 13) + (i / 79) * 17) % 576
      if (overtone >= 288) {
        overtone = 575 - overtone
      }
      signal_block[i + 32] = (phase - 256) * 31 + (overtone - 144) * 13 + (i * 157 + track * 13) % 89
      i = i + 1
    }
    let mut current = 0
    while (current < 4096) {
      let mut phase = 0
      let mut filtered = 0
      while (phase < 4) {
        slot = phase
        let mut partial = 0
        while (slot < 32) {
          partial = partial + filter_tap[slot] * signal_block[current + 32 - slot]
          slot = slot + 4
        }
        filtered = filtered + partial
        phase = phase + 1
      }
      let mut sample = filtered / 256
      if (sample > 16000) {
        let excess = sample - 16000
        sample = 16000 + excess / 4
      } else if (sample < -16000) {
        let excess = sample + 16000
        sample = -16000 + excess / 4
      }
      digest = mix(digest, sample + 65536)
      current = current + 4
    }
    track = track + 1
  }
  return digest
}
