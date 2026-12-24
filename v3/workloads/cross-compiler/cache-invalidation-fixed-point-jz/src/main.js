function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Expands overlapping build-cache invalidations through layered package dependencies, then schedules dirty outputs.
const dependency_left = new Int32Array(new ArrayBuffer(4 * 1360), 0, 1360)
const dependency_right = new Int32Array(new ArrayBuffer(4 * 1360), 0, 1360)
const invalidation = new Int32Array(new ArrayBuffer(4 * 1360), 0, 1360)
const visited_pass = new Int32Array(new ArrayBuffer(4 * 1360), 0, 1360)
const job_duration = new Int32Array(new ArrayBuffer(4 * 1360), 0, 1360)
const schedule = new Int32Array(new ArrayBuffer(4 * 1360), 0, 1360)

function __workloadChecksum() {
  let digest = 17
  let checkout_id = 0
  while (checkout_id < 24) {
    let node_id = 0
    while (node_id < 1360) {
      let stage = quot(node_id, 16)
      if (stage == 0) {
        dependency_left[node_id] = node_id
        dependency_right[node_id] = node_id
      } else {
        let parent_base = (stage - 1) * 16
        let stripe = (node_id * 31 + checkout_id * 17) % 16
        dependency_left[node_id] = parent_base + stripe
        dependency_right[node_id] = parent_base + (stripe + 1 + stage % 11) % 16
      }
      invalidation[node_id] = 0
      visited_pass[node_id] = 0
      schedule[node_id] = 0
      job_duration[node_id] = 1 + (node_id * 47 + checkout_id * 31 + stage * 17) % 59
      node_id = node_id + 1
    }
    let update = 0
    while (update < 4) {
      let leaf = (checkout_id * 31 + update * 47 + quot(update, 7)) % 16
      invalidation[leaf] = update + 1
      let lower = 16 + (checkout_id * 71 + update * 13) % 640
      invalidation[lower] = update + 1
      let wave = 0
      let changed = 1
      while (changed > 0) {
        changed = 0
        node_id = 1360
        while (node_id > 16) {
          node_id = node_id - 1
          if (invalidation[node_id] < update + 1) {
            let left = dependency_left[node_id]
            let right = dependency_right[node_id]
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
      let duration = 0
      while (node_id < 1360) {
        if (invalidation[node_id] == update + 1) {
          let delay = 0
          if (node_id >= 16) {
            let left = dependency_left[node_id]
            let right = dependency_right[node_id]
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


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
