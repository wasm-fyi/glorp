private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Expands overlapping build-cache invalidations through layered package dependencies, then schedules dirty outputs.
private var dependency_left = InlineArray<1360, Int32>(repeating: 0)
private var dependency_right = InlineArray<1360, Int32>(repeating: 0)
private var invalidation = InlineArray<1360, Int32>(repeating: 0)
private var visited_pass = InlineArray<1360, Int32>(repeating: 0)
private var job_duration = InlineArray<1360, Int32>(repeating: 0)
private var schedule = InlineArray<1360, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var checkout_id: Int32 = 0
  while (checkout_id < 24) {
    var node_id: Int32 = 0
    while (node_id < 1360) {
      var stage: Int32 = node_id / 16
      if (stage == 0) {
        dependency_left[Int(node_id)] = node_id
        dependency_right[Int(node_id)] = node_id
      } else {
        var parent_base: Int32 = (stage - 1) * 16
        var stripe: Int32 = (node_id * 31 + checkout_id * 17) % 16
        dependency_left[Int(node_id)] = parent_base + stripe
        dependency_right[Int(node_id)] = parent_base + (stripe + 1 + stage % 11) % 16
      }
      invalidation[Int(node_id)] = 0
      visited_pass[Int(node_id)] = 0
      schedule[Int(node_id)] = 0
      job_duration[Int(node_id)] = 1 + (node_id * 47 + checkout_id * 31 + stage * 17) % 59
      node_id = node_id + 1
    }
    var update: Int32 = 0
    while (update < 4) {
      var leaf: Int32 = (checkout_id * 31 + update * 47 + update / 7) % 16
      invalidation[Int(leaf)] = update + 1
      var lower: Int32 = 16 + (checkout_id * 71 + update * 13) % 640
      invalidation[Int(lower)] = update + 1
      var wave: Int32 = 0
      var changed: Int32 = 1
      while (changed > 0) {
        changed = 0
        node_id = 1360
        while (node_id > 16) {
          node_id = node_id - 1
          if (invalidation[Int(node_id)] < update + 1) {
            var left: Int32 = dependency_left[Int(node_id)]
            var right: Int32 = dependency_right[Int(node_id)]
            if (invalidation[Int(left)] == update + 1 || invalidation[Int(right)] == update + 1) {
              invalidation[Int(node_id)] = update + 1
              visited_pass[Int(node_id)] = wave + 1
              changed = changed + 1
            }
          }
        }
        wave = wave + 1
      }
      node_id = 0
      var duration: Int32 = 0
      while (node_id < 1360) {
        if (invalidation[Int(node_id)] == update + 1) {
          var delay: Int32 = 0
          if (node_id >= 16) {
            var left: Int32 = dependency_left[Int(node_id)]
            var right: Int32 = dependency_right[Int(node_id)]
            if (invalidation[Int(left)] == update + 1) {
              delay = schedule[Int(left)]
            }
            if (invalidation[Int(right)] == update + 1 && schedule[Int(right)] > delay) {
              delay = schedule[Int(right)]
            }
          }
          duration = delay + job_duration[Int(node_id)]
          schedule[Int(node_id)] = duration
          digest = mix(digest, 17 * duration + visited_pass[Int(node_id)])
          visited_pass[Int(node_id)] = 0
        }
        node_id = node_id + 1
      }
      digest = mix(digest, wave)
      update = update + 1
    }
    checkout_id = checkout_id + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
