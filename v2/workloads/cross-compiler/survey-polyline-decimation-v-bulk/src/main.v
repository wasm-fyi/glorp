module main

__global (
    coordinates_y []int
    selected []int
    stack_left []int
    stack_right []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Simplifies dense survey tracks by recursive splitting with an L1-scaled point-to-line error bound.
@[export: 'benchmark']
fn benchmark() int {
    if coordinates_y.len == 0 {
        coordinates_y = []int{len: 512, init: 0}
    }
    if selected.len == 0 {
        selected = []int{len: 512, init: 0}
    }
    if stack_left.len == 0 {
        stack_left = []int{len: 512, init: 0}
    }
    if stack_right.len == 0 {
        stack_right = []int{len: 512, init: 0}
    }
  mut digest := 17
  mut survey := 0
  for survey < 42 {
    mut point := 0
    for point < 512 {
      mut phase := (point * (3 + survey % 5)) % 190
      if phase >= 95 {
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
    mut depth := 1
    mut tolerance := 4 + survey % 14
    for depth > 0 {
      depth = depth - 1
      mut left := stack_left[depth]
      mut right := stack_right[depth]
      mut dy := coordinates_y[right] - coordinates_y[left]
      mut dx := right - left
      mut scale := dx + dy
      if dy < 0 {
        scale = dx - dy
      }
      mut furthest := 0
      mut error_value := scale * tolerance
      point = left + 1
      for point < right {
        mut vertical := coordinates_y[point] - coordinates_y[left]
        mut cross := vertical * dx - (point - left) * dy
        if cross < 0 {
          cross = 0 - cross
        }
        if cross > error_value {
          error_value = cross
          furthest = point
        }
        point = point + 1
      }
      if furthest > 0 {
        selected[furthest] = 1
        stack_left[depth] = left
        stack_right[depth] = furthest
        stack_left[depth + 1] = furthest
        stack_right[depth + 1] = right
        depth = depth + 2
      }
    }
    point = 0
    for point < 512 {
      if selected[point] == 1 {
        digest = mix(digest, point)
        digest = mix(digest, coordinates_y[point])
      }
      point = point + 1
    }
    survey = survey + 1
  }
  return digest
}
