module main

__global (
    ground []int
    exposed []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Computes directional terrain shadows and direct solar exposure from integer horizon envelopes.
@[export: 'benchmark']
fn benchmark() int {
    if ground.len == 0 {
        ground = []int{len: 3072, init: 0}
    }
    if exposed.len == 0 {
        exposed = []int{len: 3072, init: 0}
    }
  mut digest := 17
  mut latitude := 0
  for latitude < 24 {
    mut pos := 0
    for pos < 3072 {
      mut x := pos % 64
      mut y := pos / 64
      ground[pos] = 45 + ((x / 5) * (y / 7) * 19 + latitude * 53) % 173 + (x * 31 + y * 13 + latitude * 37) % 57
      exposed[pos] = 0
      pos = pos + 1
    }
    mut direction := 0
    for direction < 4 {
      mut slope := 3 + (direction * 13 + latitude * 19) % 27
      mut lines := 48
      mut steps := 64
      if direction > 1 {
        lines = 64
        steps = 48
      }
      mut line_id := 0
      for line_id < lines {
        mut step_id := 0
        mut skyline := 0
        for step_id < steps {
          pos = line_id * 64 + step_id
          if direction == 1 {
            pos = line_id * 64 + 63 - step_id
          } else if direction == 2 {
            pos = 64 * step_id + line_id
          } else if direction == 3 {
            pos = 64 * (47 - step_id) + line_id
          }
          mut projection := ground[pos] * 16 + slope * step_id
          if projection >= skyline {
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
    for pos < 3072 {
      digest = mix(digest, exposed[pos])
      pos = pos + 1
    }
    latitude = latitude + 1
  }
  return digest
}
