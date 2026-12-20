module main

__global (
    dependency_left []int
    dependency_right []int
    invalidation []int
    visited_pass []int
    job_duration []int
    schedule []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Expands overlapping build-cache invalidations through layered package dependencies, then schedules dirty outputs.
@[export: 'benchmark']
fn benchmark() int {
    if dependency_left.len == 0 {
        dependency_left = []int{len: 1360, init: 0}
    }
    if dependency_right.len == 0 {
        dependency_right = []int{len: 1360, init: 0}
    }
    if invalidation.len == 0 {
        invalidation = []int{len: 1360, init: 0}
    }
    if visited_pass.len == 0 {
        visited_pass = []int{len: 1360, init: 0}
    }
    if job_duration.len == 0 {
        job_duration = []int{len: 1360, init: 0}
    }
    if schedule.len == 0 {
        schedule = []int{len: 1360, init: 0}
    }
  mut digest := 17
  mut checkout_id := 0
  for checkout_id < 24 {
    mut node_id := 0
    for node_id < 1360 {
      mut stage := node_id / 16
      if stage == 0 {
        dependency_left[node_id] = node_id
        dependency_right[node_id] = node_id
      } else {
        mut parent_base := (stage - 1) * 16
        mut stripe := (node_id * 31 + checkout_id * 17) % 16
        dependency_left[node_id] = parent_base + stripe
        dependency_right[node_id] = parent_base + (stripe + 1 + stage % 11) % 16
      }
      invalidation[node_id] = 0
      visited_pass[node_id] = 0
      schedule[node_id] = 0
      job_duration[node_id] = 1 + (node_id * 47 + checkout_id * 31 + stage * 17) % 59
      node_id = node_id + 1
    }
    mut update := 0
    for update < 4 {
      mut leaf := (checkout_id * 31 + update * 47 + update / 7) % 16
      invalidation[leaf] = update + 1
      mut lower := 16 + (checkout_id * 71 + update * 13) % 640
      invalidation[lower] = update + 1
      mut wave := 0
      mut changed := 1
      for changed > 0 {
        changed = 0
        node_id = 1360
        for node_id > 16 {
          node_id = node_id - 1
          if invalidation[node_id] < update + 1 {
            mut left := dependency_left[node_id]
            mut right := dependency_right[node_id]
            if invalidation[left] == update + 1 || invalidation[right] == update + 1 {
              invalidation[node_id] = update + 1
              visited_pass[node_id] = wave + 1
              changed = changed + 1
            }
          }
        }
        wave = wave + 1
      }
      node_id = 0
      mut duration := 0
      for node_id < 1360 {
        if invalidation[node_id] == update + 1 {
          mut delay := 0
          if node_id >= 16 {
            mut left := dependency_left[node_id]
            mut right := dependency_right[node_id]
            if invalidation[left] == update + 1 {
              delay = schedule[left]
            }
            if invalidation[right] == update + 1 && schedule[right] > delay {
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
