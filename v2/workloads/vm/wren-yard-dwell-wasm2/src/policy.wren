class Audit {
  static run() {
    var dwell = List.filled(41, 0)
    var length = List.filled(41, 0)
    var record = List.filled(217, -1)
    var cost = 0
    for (tick in 0...831) {
      var car = (tick * 89 + (tick >> 3)) % 217
      var lane = (car * 53 + (tick >> 2)) % 41
      var old = record[car]
      if (old >= 0) {
        length[old] = length[old] - 1
        cost = cost + dwell[old] * (old + 1)
        dwell[old] = 0
        record[car] = -1
      } else {
        if (length[lane] < 6) {
          length[lane] = length[lane] + 1
          record[car] = lane
        } else {
          cost = cost + 77 + lane
        }
      }
      for (s in 0...41) {
        dwell[s] = dwell[s] + length[s]
      }
    }
    for (s in 0...41) {
      cost = cost + length[s] * dwell[s] * (s + 1)
    }
    return cost
  }
}
