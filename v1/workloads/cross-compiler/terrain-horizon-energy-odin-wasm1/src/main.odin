package main

ground: [3072]i32
exposed: [3072]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Computes directional terrain shadows and direct solar exposure from integer horizon envelopes.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  latitude: i32 = 0
  for (latitude < 24) {
    pos: i32 = 0
    for (pos < 3072) {
      x: i32 = pos % 64
      y: i32 = pos / 64
      ground[pos] = 45 + ((x / 5) * (y / 7) * 19 + latitude * 53) % 173 + (x * 31 + y * 13 + latitude * 37) % 57
      exposed[pos] = 0
      pos = pos + 1
    }
    direction: i32 = 0
    for (direction < 4) {
      slope: i32 = 3 + (direction * 13 + latitude * 19) % 27
      lines: i32 = 48
      steps: i32 = 64
      if (direction > 1) {
        lines = 64
        steps = 48
      }
      line_id: i32 = 0
      for (line_id < lines) {
        step_id: i32 = 0
        skyline: i32 = 0
        for (step_id < steps) {
          pos = line_id * 64 + step_id
          if (direction == 1) {
            pos = line_id * 64 + 63 - step_id
          } else if (direction == 2) {
            pos = 64 * step_id + line_id
          } else if (direction == 3) {
            pos = 64 * (47 - step_id) + line_id
          }
          projection: i32 = ground[pos] * 16 + slope * step_id
          if (projection >= skyline) {
            exposed[pos] = exposed[pos] + 20 + slope
            skyline = projection
          }
          step_id = step_id + 1
        }
        line_id = line_id + 1
      }
      direction = direction + 1
    }
    pos = 0
    for (pos < 3072) {
      digest = mix(digest, exposed[pos])
      pos = pos + 1
    }
    latitude = latitude + 1
  }
  return digest
}
