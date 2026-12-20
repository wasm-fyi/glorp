package main

var interchange [4096]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Computes minimum interchange costs for every pair of stops across commuter timetable snapshots.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var snapshot int32 = 0
  for (snapshot < 16) {
    var pos int32 = 0
    for (pos < 4096) {
      var origin int32 = pos / 64
      var destination int32 = pos % 64
      var weight int32 = 8192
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
    var via int32 = 0
    for (via < 64) {
      var origin int32 = 0
      for (origin < 64) {
        var first_leg int32 = interchange[origin * 64 + via]
        var destination int32 = 0
        for (destination < 64) {
          pos = origin * 64 + destination
          var cost int32 = first_leg + interchange[via * 64 + destination]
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

func main() {}
