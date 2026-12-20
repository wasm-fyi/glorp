module main

__global (
    head_at []int
    next_event []int
    height_of []int
    population []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Extracts an industrial floor obstruction skyline using linked interval events and a bounded height multiset.
@[export: 'benchmark']
fn benchmark() int {
    if head_at.len == 0 {
        head_at = []int{len: 513, init: 0}
    }
    if next_event.len == 0 {
        next_event = []int{len: 1537, init: 0}
    }
    if height_of.len == 0 {
        height_of = []int{len: 1537, init: 0}
    }
    if population.len == 0 {
        population = []int{len: 257, init: 0}
    }
  mut digest := 17
  mut facility := 0
  for facility < 30 {
    mut x := 0
    for x <= 512 {
      head_at[x] = 0
      x = x + 1
    }
    mut elevation := 0
    for elevation <= 256 {
      population[elevation] = 0
      elevation = elevation + 1
    }
    mut item := 0
    for item < 768 {
      mut left := (item * 131 + (item / 29) * 17 + facility * 67) % 512
      mut right := left + 2 + (item * 17 + facility * 23) % 57
      if right > 512 {
        right = 512
      }
      elevation = 1 + (item * 31 + (item / 17) * 7 + facility * 43) % 256
      mut open_edge := item * 2 + 1
      mut close_edge := open_edge + 1
      next_event[open_edge] = head_at[left]
      height_of[open_edge] = elevation
      head_at[left] = open_edge
      next_event[close_edge] = head_at[right]
      height_of[close_edge] = elevation
      head_at[right] = close_edge
      item = item + 1
    }
    x = 0
    mut peak := 0
    mut previous := 0
    mut filled_area := 0
    for x <= 512 {
      mut event_id := head_at[x]
      for event_id > 0 {
        elevation = height_of[event_id]
        if event_id % 2 == 1 {
          population[elevation] = population[elevation] + 1
          if elevation > peak {
            peak = elevation
          }
        } else {
          population[elevation] = population[elevation] - 1
        }
        event_id = next_event[event_id]
      }
      for peak > 0 && population[peak] == 0 {
        peak = peak - 1
      }
      if peak != previous {
        digest = mix(digest, x)
        digest = mix(digest, peak)
        previous = peak
      }
      filled_area = filled_area + peak
      x = x + 1
    }
    digest = mix(digest, filled_area)
    facility = facility + 1
  }
  return digest
}
