package main

interchange: [4096]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Computes minimum interchange costs for every pair of stops across commuter timetable snapshots.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  snapshot: i32 = 0
  for (snapshot < 16) {
    pos: i32 = 0
    for (pos < 4096) {
      origin: i32 = pos / 64
      destination: i32 = pos % 64
      weight: i32 = 8192
      if (origin == destination) {
        weight = 0
      } else if ((origin * 17 + destination * 31 + snapshot * 13) % 97 < 10) {
        weight = 1 + (pos * 29 + snapshot * 43) % 149
      } else if (destination == (origin + 1) % 64) {
        weight = 8 + (origin + snapshot) % 23
      }
      interchange[pos] = weight
      pos = pos + 1
    }
    via: i32 = 0
    for (via < 64) {
      origin: i32 = 0
      for (origin < 64) {
        first_leg: i32 = interchange[origin * 64 + via]
        destination: i32 = 0
        for (destination < 64) {
          pos = origin * 64 + destination
          cost: i32 = first_leg + interchange[via * 64 + destination]
          if (cost < interchange[pos]) {
            interchange[pos] = cost
          }
          destination = destination + 1
        }
        origin = origin + 1
      }
      via = via + 1
    }
    pos = 0
    for (pos < 4096) {
      digest = mix(digest, interchange[pos])
      pos = pos + 1
    }
    snapshot = snapshot + 1
  }
  return digest
}
