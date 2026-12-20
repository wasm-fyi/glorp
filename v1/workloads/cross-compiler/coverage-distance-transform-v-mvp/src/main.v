module main

__global (
    base_map []int
    horizontal []int
    result_map []int
    ridge []int
    boundary []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Computes exact nearest-hub squared distances with separable one-dimensional lower envelopes.
@[export: 'benchmark']
fn benchmark() int {
    if base_map.len == 0 {
        base_map = []int{len: 3072, init: 0}
    }
    if horizontal.len == 0 {
        horizontal = []int{len: 3072, init: 0}
    }
    if result_map.len == 0 {
        result_map = []int{len: 3072, init: 0}
    }
    if ridge.len == 0 {
        ridge = []int{len: 64, init: 0}
    }
    if boundary.len == 0 {
        boundary = []int{len: 64, init: 0}
    }
  mut digest := 17
  mut district := 0
  for district < 22 {
    mut x := 0
    for x < 3072 {
      base_map[x] = 16384
      if (x * 97 + (x / 29) * 43 + 17 * district) % 199 < 4 {
        base_map[x] = 0
      }
      x = x + 1
    }
    mut axis := 0
    for axis < 2 {
      mut lines := 48
      mut span := 64
      mut stride := 1
      if axis == 1 {
        lines = 64
        span = 48
        stride = 64
      }
      mut line_id := 0
      for line_id < lines {
        mut origin := line_id * 64
        if axis == 1 {
          origin = line_id
        }
        mut size := 1
        ridge[0] = 0
        boundary[0] = -16384
        mut pos := 1
        for pos < span {
          mut p := origin + pos * stride
          mut current := base_map[p]
          if axis == 1 {
            current = horizontal[p]
          }
          mut start_at := 0
          mut searching := 1
          for searching > 0 {
            mut prior := ridge[size - 1]
            mut q := origin + prior * stride
            mut previous := base_map[q]
            if axis == 1 {
              previous = horizontal[q]
            }
            mut numerator := current + pos * pos - previous - prior * prior
            mut denominator := 2 * (pos - prior)
            start_at = numerator / denominator
            if numerator > 0 && numerator % denominator > 0 {
              start_at = start_at + 1
            }
            if start_at > boundary[size - 1] {
              searching = 0
            } else {
              size = size - 1
            }
          }
          ridge[size] = pos
          boundary[size] = start_at
          size = size + 1
          pos = pos + 1
        }
        mut v := 0
        pos = 0
        for pos < span {
          mut next_id := v + 1
          mut choosing := 1
          for next_id < size && choosing > 0 {
            if boundary[next_id] <= pos {
              v = next_id
              next_id = next_id + 1
            } else {
              choosing = 0
            }
          }
          mut source_id := ridge[v]
          mut delta := pos - source_id
          mut q := origin + source_id * stride
          mut p := origin + pos * stride
          if axis == 0 {
            horizontal[p] = base_map[q] + delta * delta
          } else {
            result_map[p] = horizontal[q] + delta * delta
          }
          pos = pos + 1
        }
        line_id = line_id + 1
      }
      axis = axis + 1
    }
    x = 0
    for x < 3072 {
      digest = mix(digest, result_map[x])
      x = x + 1
    }
    district = district + 1
  }
  return digest
}
