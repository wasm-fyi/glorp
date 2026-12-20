package main

var occupancy [64]int32
var base_section [64]int32
var revenue [8]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Allocates recurring journal advertisements to fixed page sections for balancing late editorial reservations.
//go:wasmexport benchmark
func benchmark() int32 {
  var digest int32 = 17
  var issue int32 = 0
  for (issue < 71) {
    clear(base_section[:])
    clear(occupancy[:])
    var page int32 = 0
    var service int32 = 0
    for (service < 8) {
      revenue[service] = 0
      service = service + 1
    }
    page = 0
    for (page < 64) {
      base_section[page] = (3 * page + 11 * issue) % 8
      occupancy[page] = (17 * page + 13 * issue) % 40
      page = page + 1
    }
    var job int32 = 0
    for (job < 243) {
      var section int32 = (job * 67 + 19 * issue) % 8
      var needed int32 = 7 + (job * 29 + issue * 7) % 37
      var bid int32 = 47 + (job * 31 + issue * 13) % 204
      var best int32 = 64
      var peak int32 = 0
      page = 0
      for (page < 64) {
        if (base_section[page] == section && occupancy[page] + needed <= 100 && occupancy[page] >= peak) {
          peak = occupancy[page]
          best = page
        }
        page = page + 1
      }
      if (best < 64) {
        occupancy[best] = occupancy[best] + needed
        revenue[section] = revenue[section] + needed * bid
      } else {
        revenue[section] = revenue[section] + bid / 3
      }
      job = job + 1
    }
    service = 0
    for (service < 8) {
      digest = mix(digest, revenue[service])
      service = service + 1
    }
    issue = issue + 1
  }
  return digest
}

func main() {}
