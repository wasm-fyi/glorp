package main

signal_block: [4128]i32
filter_tap: [32]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Decimates multi-channel recording segments with an integer polyphase FIR and a soft output limiter.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  track: i32 = 0
  for (track < 30) {
    slot: i32 = 0
    for (slot < 32) {
      distance: i32 = slot
      if (slot >= 16) {
        distance = 31 - slot
      }
      coefficient: i32 = distance * (distance + 1)
      if (distance % 6 < 3 && distance < 12) {
        coefficient = 0 - coefficient
      }
      filter_tap[slot] = coefficient
      signal_block[slot] = 0
      slot = slot + 1
    }
    i: i32 = 0
    for (i < 4096) {
      phase: i32 = (i * (31 + track % 11)) % 1024
      if (phase >= 512) {
        phase = 1023 - phase
      }
      overtone: i32 = (i * (47 + track % 13) + (i / 79) * 17) % 576
      if (overtone >= 288) {
        overtone = 575 - overtone
      }
      signal_block[i + 32] = (phase - 256) * 31 + (overtone - 144) * 13 + (i * 157 + track * 13) % 89
      i = i + 1
    }
    current: i32 = 0
    for (current < 4096) {
      phase: i32 = 0
      filtered: i32 = 0
      for (phase < 4) {
        slot = phase
        partial: i32 = 0
        for (slot < 32) {
          partial = partial + filter_tap[slot] * signal_block[current + 32 - slot]
          slot = slot + 4
        }
        filtered = filtered + partial
        phase = phase + 1
      }
      sample: i32 = filtered / 256
      if (sample > 16000) {
        excess: i32 = sample - 16000
        sample = 16000 + excess / 4
      } else if (sample < -16000) {
        excess: i32 = sample + 16000
        sample = -16000 + excess / 4
      }
      digest = mix(digest, sample + 65536)
      current = current + 4
    }
    track = track + 1
  }
  return digest
}
