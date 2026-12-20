private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Reconciles pallet mass against bay axle limits and moves overflow stock through a neighboring consolidation lane.
private var mass = InlineArray<90, Int32>(repeating: 0)
private var overflow = InlineArray<90, Int32>(repeating: 0)
private var transferred = InlineArray<90, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var run_id: Int32 = 0
  while (run_id < 36) {
    var bay: Int32 = 0
    while (bay < 90) {
      mass[Int(bay)] = 0
      overflow[Int(bay)] = 0
      transferred[Int(bay)] = 0
      bay = bay + 1
    }
    var load_id: Int32 = 0
    while (load_id < 3810) {
      bay = (13 * load_id + 19 * (load_id / 7) + 23 * run_id) % 90
      var pieces: Int32 = 24 + (5 * load_id + 11 * run_id) % 263
      var left: Int32 = pieces
      var routes: Int32 = 0
      while (left > 0 && routes < 4) {
        var headroom: Int32 = 1078 + (61 * bay + 19 * run_id) % 642 - mass[Int(bay)]
        var moved: Int32 = left
        if (headroom < moved) {
          moved = headroom
        }
        mass[Int(bay)] = mass[Int(bay)] + moved
        transferred[Int(bay)] = transferred[Int(bay)] + routes * moved
        left = left - moved
        bay = (bay + 11) % 90
        routes = routes + 1
      }
      overflow[Int(bay)] = overflow[Int(bay)] + left
      if (load_id % 7 == 6) {
        var served_bay: Int32 = (37 * load_id + run_id) % 90
        mass[Int(served_bay)] = mass[Int(served_bay)] / 4
      }
      load_id = load_id + 1
    }
    bay = 0
    while (bay < 90) {
      digest = mix(digest, mass[Int(bay)] + 5 * overflow[Int(bay)] + transferred[Int(bay)])
      bay = bay + 1
    }
    run_id = run_id + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
