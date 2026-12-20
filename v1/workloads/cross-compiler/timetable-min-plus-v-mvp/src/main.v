module main

__global (
    interchange []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Computes minimum interchange costs for every pair of stops across commuter timetable snapshots.
@[export: 'benchmark']
fn benchmark() int {
    if interchange.len == 0 {
        interchange = []int{len: 4096, init: 0}
    }
  mut digest := 17
  mut snapshot := 0
  for snapshot < 16 {
    mut pos := 0
    for pos < 4096 {
      mut origin := pos / 64
      mut destination := pos % 64
      mut weight := 8192
      if origin == destination {
        weight = 0
      } else if (origin * 17 + destination * 31 + snapshot * 13) % 97 < 10 {
        weight = 1 + (pos * 29 + snapshot * 43) % 149
      } else if destination == (origin + 1) % 64 {
        weight = 8 + (origin + snapshot) % 23
      }
      interchange[pos] = weight
      pos = pos + 1
    }
    mut via := 0
    for via < 64 {
      mut origin := 0
      for origin < 64 {
        mut first_leg := interchange[origin * 64 + via]
        mut destination := 0
        for destination < 64 {
          pos = origin * 64 + destination
          mut cost := first_leg + interchange[via * 64 + destination]
          if cost < interchange[pos] {
            interchange[pos] = cost
          }
          destination = destination + 1
        }
        origin = origin + 1
      }
      via = via + 1
    }
    pos = 0
    for pos < 4096 {
      digest = mix(digest, interchange[pos])
      pos = pos + 1
    }
    snapshot = snapshot + 1
  }
  return digest
}
