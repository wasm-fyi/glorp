package main

coordinates_y: [512]i32
selected: [512]i32
stack_left: [512]i32
stack_right: [512]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Simplifies dense survey tracks by recursive splitting with an L1-scaled point-to-line error bound.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  survey: i32 = 0
  for (survey < 42) {
    point: i32 = 0
    for (point < 512) {
      phase: i32 = (point * (3 + survey % 5)) % 190
      if (phase >= 95) {
        phase = 190 - phase
      }
      coordinates_y[point] = phase * (2 + (point / 113) % 3) + (point * 19 + survey * 23) % 27
      selected[point] = 0
      point = point + 1
    }
    selected[0] = 1
    selected[511] = 1
    stack_left[0] = 0
    stack_right[0] = 511
    depth: i32 = 1
    tolerance: i32 = 4 + survey % 14
    for (depth > 0) {
      depth = depth - 1
      left: i32 = stack_left[depth]
      right: i32 = stack_right[depth]
      dy: i32 = coordinates_y[right] - coordinates_y[left]
      dx: i32 = right - left
      scale: i32 = dx + dy
      if (dy < 0) {
        scale = dx - dy
      }
      furthest: i32 = 0
      error_value: i32 = scale * tolerance
      point = left + 1
      for (point < right) {
        vertical: i32 = coordinates_y[point] - coordinates_y[left]
        cross: i32 = vertical * dx - (point - left) * dy
        if (cross < 0) {
          cross = 0 - cross
        }
        if (cross > error_value) {
          error_value = cross
          furthest = point
        }
        point = point + 1
      }
      if (furthest > 0) {
        selected[furthest] = 1
        stack_left[depth] = left
        stack_right[depth] = furthest
        stack_left[depth + 1] = furthest
        stack_right[depth + 1] = right
        depth = depth + 2
      }
    }
    point = 0
    for (point < 512) {
      if (selected[point] == 1) {
        digest = mix(digest, point)
        digest = mix(digest, coordinates_y[point])
      }
      point = point + 1
    }
    survey = survey + 1
  }
  return digest
}
