class Audit {
  static run() {
    var capacity = List.filled(32, 0)
    for (r in 0...32) capacity[r] = (r * 17 % 47) + 31
    var drain = 0
    var discarded = 0
    var cooling = List.filled(32, 0)
    for (window in 0...344) {
      var current = List.filled(32, 0)
      for (r in 0...32) {
        var demand = (window * (r + 11) + r * r) % 127
        var allowance = capacity[r] - cooling[r]
        if (allowance < 0) allowance = 0
        var local = demand.min(allowance)
        var remote = ((r << 1) ^ (window & 15)) & 31
        current[r] = current[r] + local
        current[remote] = current[remote] + demand - local
      }
      for (r in 0...32) {
        var served = current[r].min(capacity[r])
        drain = drain + served * (r + 1)
        discarded = discarded + current[r] - served
        cooling[r] = ((cooling[r] * 2 + served) / 5).floor
      }
    }
    return drain + discarded * 71
  }
}
