package main

dependency_left: [1360]i32
dependency_right: [1360]i32
invalidation: [1360]i32
visited_pass: [1360]i32
job_duration: [1360]i32
schedule: [1360]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Expands overlapping build-cache invalidations through layered package dependencies, then schedules dirty outputs.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  checkout_id: i32 = 0
  for (checkout_id < 24) {
    node_id: i32 = 0
    for (node_id < 1360) {
      stage: i32 = node_id / 16
      if (stage == 0) {
        dependency_left[node_id] = node_id
        dependency_right[node_id] = node_id
      } else {
        parent_base: i32 = (stage - 1) * 16
        stripe: i32 = (node_id * 31 + checkout_id * 17) % 16
        dependency_left[node_id] = parent_base + stripe
        dependency_right[node_id] = parent_base + (stripe + 1 + stage % 11) % 16
      }
      invalidation[node_id] = 0
      visited_pass[node_id] = 0
      schedule[node_id] = 0
      job_duration[node_id] = 1 + (node_id * 47 + checkout_id * 31 + stage * 17) % 59
      node_id = node_id + 1
    }
    update: i32 = 0
    for (update < 4) {
      leaf: i32 = (checkout_id * 31 + update * 47 + update / 7) % 16
      invalidation[leaf] = update + 1
      lower: i32 = 16 + (checkout_id * 71 + update * 13) % 640
      invalidation[lower] = update + 1
      wave: i32 = 0
      changed: i32 = 1
      for (changed > 0) {
        changed = 0
        node_id = 1360
        for (node_id > 16) {
          node_id = node_id - 1
          if (invalidation[node_id] < update + 1) {
            left: i32 = dependency_left[node_id]
            right: i32 = dependency_right[node_id]
            if (invalidation[left] == update + 1 || invalidation[right] == update + 1) {
              invalidation[node_id] = update + 1
              visited_pass[node_id] = wave + 1
              changed = changed + 1
            }
          }
        }
        wave = wave + 1
      }
      node_id = 0
      duration: i32 = 0
      for (node_id < 1360) {
        if (invalidation[node_id] == update + 1) {
          delay: i32 = 0
          if (node_id >= 16) {
            left: i32 = dependency_left[node_id]
            right: i32 = dependency_right[node_id]
            if (invalidation[left] == update + 1) {
              delay = schedule[left]
            }
            if (invalidation[right] == update + 1 && schedule[right] > delay) {
              delay = schedule[right]
            }
          }
          duration = delay + job_duration[node_id]
          schedule[node_id] = duration
          digest = mix(digest, 17 * duration + visited_pass[node_id])
          visited_pass[node_id] = 0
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
