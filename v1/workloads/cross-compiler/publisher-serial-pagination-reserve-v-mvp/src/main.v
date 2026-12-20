module main

__global (
    occupancy []int
    base_section []int
    revenue []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Allocates recurring journal advertisements to fixed page sections while balancing late editorial reservations.
@[export: 'benchmark']
fn benchmark() int {
    if occupancy.len == 0 {
        occupancy = []int{len: 64, init: 0}
    }
    if base_section.len == 0 {
        base_section = []int{len: 64, init: 0}
    }
    if revenue.len == 0 {
        revenue = []int{len: 8, init: 0}
    }
  mut digest := 17
  mut issue := 0
  for issue < 71 {
    mut page := 0
    for page < 64 {
      base_section[page] = 0
      occupancy[page] = 0
      page = page + 1
    }
    mut service := 0
    for service < 8 {
      revenue[service] = 0
      service = service + 1
    }
    page = 0
    for page < 64 {
      base_section[page] = (3 * page + 11 * issue) % 8
      occupancy[page] = (17 * page + 13 * issue) % 40
      page = page + 1
    }
    mut job := 0
    for job < 243 {
      mut section := (job * 67 + 19 * issue) % 8
      mut needed := 7 + (job * 29 + issue * 7) % 37
      mut bid := 47 + (job * 31 + issue * 13) % 204
      mut best := 64
      mut peak := 0
      page = 0
      for page < 64 {
        if base_section[page] == section && occupancy[page] + needed <= 100 && occupancy[page] >= peak {
          peak = occupancy[page]
          best = page
        }
        page = page + 1
      }
      if best < 64 {
        occupancy[best] = occupancy[best] + needed
        revenue[section] = revenue[section] + needed * bid
      } else {
        revenue[section] = revenue[section] + bid / 3
      }
      job = job + 1
    }
    service = 0
    for service < 8 {
      digest = mix(digest, revenue[service])
      service = service + 1
    }
    issue = issue + 1
  }
  return digest
}
