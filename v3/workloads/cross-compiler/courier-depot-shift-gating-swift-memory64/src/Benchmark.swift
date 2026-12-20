private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Smooths per-depot dispatch demand under volume windows, short retry queues and hysteretic staffing limits.
private var accepted = InlineArray<64, Int32>(repeating: 0)
private var waits = InlineArray<64, Int32>(repeating: 0)
private var active_staff = InlineArray<64, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var cycle: Int32 = 0
  while (cycle < 33) {
    var depot: Int32 = 0
    while (depot < 64) {
      accepted[Int(depot)] = 0
      waits[Int(depot)] = 0
      active_staff[Int(depot)] = 0
      depot = depot + 1
    }
    var minute: Int32 = 0
    while (minute < 360) {
      depot = 0
      while (depot < 64) {
        var inbound: Int32 = (31 * depot + 29 * minute + (minute / 17) * cycle) % 91
        var waiting: Int32 = waits[Int(depot)] + inbound
        if (waiting > 81 && active_staff[Int(depot)] < 6) {
          active_staff[Int(depot)] = active_staff[Int(depot)] + 1
        } else if (waiting < 29 && active_staff[Int(depot)] > 0) {
          active_staff[Int(depot)] = active_staff[Int(depot)] - 1
        }
        var shipped: Int32 = 14 + active_staff[Int(depot)] * 6 + depot % 11
        if (shipped > waiting) {
          shipped = waiting
        }
        waits[Int(depot)] = waiting - shipped
        if (waits[Int(depot)] > 137) {
          waits[Int(depot)] = 137
        }
        accepted[Int(depot)] = accepted[Int(depot)] + shipped
        depot = depot + 1
      }
      minute = minute + 1
    }
    depot = 0
    while (depot < 64) {
      digest = mix(digest, accepted[Int(depot)] + 91 * waits[Int(depot)] + active_staff[Int(depot)])
      depot = depot + 1
    }
    cycle = cycle + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
