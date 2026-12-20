package main

head_at: [513]i32
next_event: [1537]i32
height_of: [1537]i32
population: [257]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Extracts an industrial floor obstruction skyline using linked interval events and a bounded height multiset.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  facility: i32 = 0
  for (facility < 30) {
    x: i32 = 0
    for (x <= 512) {
      head_at[x] = 0
      x = x + 1
    }
    elevation: i32 = 0
    for (elevation <= 256) {
      population[elevation] = 0
      elevation = elevation + 1
    }
    item: i32 = 0
    for (item < 768) {
      left: i32 = (item * 131 + (item / 29) * 17 + facility * 67) % 512
      right: i32 = left + 2 + (item * 17 + facility * 23) % 57
      if (right > 512) {
        right = 512
      }
      elevation = 1 + (item * 31 + (item / 17) * 7 + facility * 43) % 256
      open_edge: i32 = item * 2 + 1
      close_edge: i32 = open_edge + 1
      next_event[open_edge] = head_at[left]
      height_of[open_edge] = elevation
      head_at[left] = open_edge
      next_event[close_edge] = head_at[right]
      height_of[close_edge] = elevation
      head_at[right] = close_edge
      item = item + 1
    }
    x = 0
    peak: i32 = 0
    previous: i32 = 0
    filled_area: i32 = 0
    for (x <= 512) {
      event_id: i32 = head_at[x]
      for (event_id > 0) {
        elevation = height_of[event_id]
        if (event_id % 2 == 1) {
          population[elevation] = population[elevation] + 1
          if (elevation > peak) {
            peak = elevation
          }
        } else {
          population[elevation] = population[elevation] - 1
        }
        event_id = next_event[event_id]
      }
      for (peak > 0 && population[peak] == 0) {
        peak = peak - 1
      }
      if (peak != previous) {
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
