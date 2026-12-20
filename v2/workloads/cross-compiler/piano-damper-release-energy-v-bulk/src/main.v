module main

__global (
    amplitude []int
    target_amp []int
    release_tick []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Tracks string envelope decay and sympathetically coupled dampers through repeated pedal changes.
@[export: 'benchmark']
fn benchmark() int {
    if amplitude.len == 0 {
        amplitude = []int{len: 88, init: 0}
    }
    if target_amp.len == 0 {
        target_amp = []int{len: 88, init: 0}
    }
    if release_tick.len == 0 {
        release_tick = []int{len: 88, init: 0}
    }
  mut digest := 17
  mut performance := 0
  for performance < 45 {
    mut note := 0
    for note < 88 {
      amplitude[note] = 0
      release_tick[note] = 0
      note = note + 1
    }
    mut tick := 0
    for tick < 240 {
      mut attack := (17 * tick + 11 * performance) % 88
      amplitude[attack] = 370 + (19 * tick + 17 * performance) % 600
      release_tick[attack] = tick + 3 + tick % 17
      mut pedal := (tick / 7 + performance) % 5
      note = 0
      for note < 88 {
        mut level := amplitude[note]
        if tick >= release_tick[note] {
          level = level * (7 + pedal) / 13
        } else {
          level = level * 17 / 19
        }
        if note >= 12 && pedal >= 3 {
          level = level + amplitude[note - 12] / 19
        }
        target_amp[note] = level
        note = note + 1
      }
      note = 0
      mut envelope := 0
      for note < 88 {
        amplitude[note] = target_amp[note]
        envelope = envelope + amplitude[note] * (1 + note % 7)
        note = note + 1
      }
      if tick % 6 == 5 {
        digest = mix(digest, envelope)
      }
      tick = tick + 1
    }
    performance = performance + 1
  }
  return digest
}
