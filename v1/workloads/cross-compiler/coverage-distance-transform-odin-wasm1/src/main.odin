package main

base_map: [3072]i32
horizontal: [3072]i32
result_map: [3072]i32
ridge: [64]i32
boundary: [64]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Computes exact nearest-hub squared distances with separable one-dimensional lower envelopes.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  district: i32 = 0
  for (district < 22) {
    x: i32 = 0
    for (x < 3072) {
      base_map[x] = 16384
      if ((x * 97 + (x / 29) * 43 + 17 * district) % 199 < 4) {
        base_map[x] = 0
      }
      x = x + 1
    }
    axis: i32 = 0
    for (axis < 2) {
      lines: i32 = 48
      span: i32 = 64
      stride: i32 = 1
      if (axis == 1) {
        lines = 64
        span = 48
        stride = 64
      }
      line_id: i32 = 0
      for (line_id < lines) {
        origin: i32 = line_id * 64
        if (axis == 1) {
          origin = line_id
        }
        size: i32 = 1
        ridge[0] = 0
        boundary[0] = -16384
        pos: i32 = 1
        for (pos < span) {
          p: i32 = origin + pos * stride
          current: i32 = base_map[p]
          if (axis == 1) {
            current = horizontal[p]
          }
          start_at: i32 = 0
          searching: i32 = 1
          for (searching > 0) {
            prior: i32 = ridge[size - 1]
            q: i32 = origin + prior * stride
            previous: i32 = base_map[q]
            if (axis == 1) {
              previous = horizontal[q]
            }
            numerator: i32 = current + pos * pos - previous - prior * prior
            denominator: i32 = 2 * (pos - prior)
            start_at = numerator / denominator
            if (numerator > 0 && numerator % denominator > 0) {
              start_at = start_at + 1
            }
            if (start_at > boundary[size - 1]) {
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
        v: i32 = 0
        pos = 0
        for (pos < span) {
          next_id: i32 = v + 1
          choosing: i32 = 1
          for (next_id < size && choosing > 0) {
            if (boundary[next_id] <= pos) {
              v = next_id
              next_id = next_id + 1
            } else {
              choosing = 0
            }
          }
          source_id: i32 = ridge[v]
          delta: i32 = pos - source_id
          q: i32 = origin + source_id * stride
          p: i32 = origin + pos * stride
          if (axis == 0) {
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
    for (x < 3072) {
      digest = mix(digest, result_map[x])
      x = x + 1
    }
    district = district + 1
  }
  return digest
}
