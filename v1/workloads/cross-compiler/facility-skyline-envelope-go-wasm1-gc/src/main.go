package main

var head_at [513]int32
var next_event [1537]int32
var height_of [1537]int32
var population [257]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Extracts an industrial floor obstruction skyline using linked interval events and a bounded height multiset.
//go:wasmexport benchmark
func benchmark() int32 {
  var digest int32 = 17
  var facility int32 = 0
  for (facility < 30) {
    var x int32 = 0
    for (x <= 512) {
      head_at[x] = 0
      x = x + 1
    }
    var elevation int32 = 0
    for (elevation <= 256) {
      population[elevation] = 0
      elevation = elevation + 1
    }
    var item int32 = 0
    for (item < 768) {
      var left int32 = (item * 131 + (item / 29) * 17 + facility * 67) % 512
      var right int32 = left + 2 + (item * 17 + facility * 23) % 57
      if (right > 512) {
        right = 512
      }
      elevation = 1 + (item * 31 + (item / 17) * 7 + facility * 43) % 256
      var open_edge int32 = item * 2 + 1
      var close_edge int32 = open_edge + 1
      next_event[open_edge] = head_at[left]
      height_of[open_edge] = elevation
      head_at[left] = open_edge
      next_event[close_edge] = head_at[right]
      height_of[close_edge] = elevation
      head_at[right] = close_edge
      item = item + 1
    }
    x = 0
    var peak int32 = 0
    var previous int32 = 0
    var filled_area int32 = 0
    for (x <= 512) {
      var event_id int32 = head_at[x]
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

func main() {}
