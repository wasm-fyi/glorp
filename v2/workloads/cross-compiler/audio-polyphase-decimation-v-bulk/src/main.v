module main

__global (
    signal_block []int
    filter_tap []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Decimates multi-channel recording segments with an integer polyphase FIR and a soft output limiter.
@[export: 'benchmark']
fn benchmark() int {
    if signal_block.len == 0 {
        signal_block = []int{len: 4128, init: 0}
    }
    if filter_tap.len == 0 {
        filter_tap = []int{len: 32, init: 0}
    }
  mut digest := 17
  mut track := 0
  for track < 30 {
    mut slot := 0
    for slot < 32 {
      mut distance := slot
      if slot >= 16 {
        distance = 31 - slot
      }
      mut coefficient := distance * (distance + 1)
      if distance % 6 < 3 && distance < 12 {
        coefficient = 0 - coefficient
      }
      filter_tap[slot] = coefficient
      signal_block[slot] = 0
      slot = slot + 1
    }
    mut i := 0
    for i < 4096 {
      mut phase := (i * (31 + track % 11)) % 1024
      if phase >= 512 {
        phase = 1023 - phase
      }
      mut overtone := (i * (47 + track % 13) + (i / 79) * 17) % 576
      if overtone >= 288 {
        overtone = 575 - overtone
      }
      signal_block[i + 32] = (phase - 256) * 31 + (overtone - 144) * 13 + (i * 157 + track * 13) % 89
      i = i + 1
    }
    mut current := 0
    for current < 4096 {
      mut phase := 0
      mut filtered := 0
      for phase < 4 {
        slot = phase
        mut partial := 0
        for slot < 32 {
          partial = partial + filter_tap[slot] * signal_block[current + 32 - slot]
          slot = slot + 4
        }
        filtered = filtered + partial
        phase = phase + 1
      }
      mut sample := filtered / 256
      if sample > 16000 {
        mut excess := sample - 16000
        sample = 16000 + excess / 4
      } else if sample < -16000 {
        mut excess := sample + 16000
        sample = -16000 + excess / 4
      }
      digest = mix(digest, sample + 65536)
      current = current + 4
    }
    track = track + 1
  }
  return digest
}
