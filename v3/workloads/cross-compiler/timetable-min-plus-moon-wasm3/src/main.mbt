// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Computes minimum interchange costs for every pair of stops across commuter timetable snapshots.
///|
pub fn benchmark() -> Int {
  let interchange : FixedArray[Int] = FixedArray::make(4096, 0)
  let mut digest = 17
  let mut snapshot = 0
  while (snapshot < 16) {
    let mut pos = 0
    while (pos < 4096) {
      let origin = pos / 64
      let destination = pos % 64
      let mut weight = 8192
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
    let mut via = 0
    while (via < 64) {
      let mut origin = 0
      while (origin < 64) {
        let first_leg = interchange[origin * 64 + via]
        let mut destination = 0
        while (destination < 64) {
          pos = origin * 64 + destination
          let cost = first_leg + interchange[via * 64 + destination]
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
    while (pos < 4096) {
      digest = mix(digest, interchange[pos])
      pos = pos + 1
    }
    snapshot = snapshot + 1
  }
  return digest
}
