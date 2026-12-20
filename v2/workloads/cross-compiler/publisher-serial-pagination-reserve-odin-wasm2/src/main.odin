package main

occupancy: [64]i32
base_section: [64]i32
revenue: [8]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Allocates recurring journal advertisements to fixed page sections for balancing late editorial reservations.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  issue: i32 = 0
  for (issue < 71) {
    base_section = {}
    occupancy = {}
    page: i32 = 0
    service: i32 = 0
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
    job: i32 = 0
    for (job < 243) {
      section: i32 = (job * 67 + 19 * issue) % 8
      needed: i32 = 7 + (job * 29 + issue * 7) % 37
      bid: i32 = 47 + (job * 31 + issue * 13) % 204
      best: i32 = 64
      peak: i32 = 0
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
