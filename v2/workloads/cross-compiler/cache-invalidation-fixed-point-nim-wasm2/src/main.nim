{.push checks: off.}

var dependency_left: array[1360, int32]
var dependency_right: array[1360, int32]
var invalidation: array[1360, int32]
var visited_pass: array[1360, int32]
var job_duration: array[1360, int32]
var schedule: array[1360, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Expands overlapping build-cache invalidations through layered package dependencies, then schedules dirty outputs.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var checkout_id: int32 = 0
  while (checkout_id < 24):
    zeroMem(addr invalidation[0], sizeof(invalidation))
    zeroMem(addr visited_pass[0], sizeof(visited_pass))
    zeroMem(addr schedule[0], sizeof(schedule))
    var node_id: int32 = 0
    while (node_id < 1360):
      var stage: int32 = node_id div 16
      if (stage == 0):
        dependency_left[node_id] = node_id
        dependency_right[node_id] = node_id
      else:
        var parent_base: int32 = (stage - 1) * 16
        var stripe: int32 = (node_id * 31 + checkout_id * 17) mod 16
        dependency_left[node_id] = parent_base + stripe
        dependency_right[node_id] = parent_base + (stripe + 1 + stage mod 11) mod 16
      job_duration[node_id] = 1 + (node_id * 47 + checkout_id * 31 + stage * 17) mod 59
      node_id = node_id + 1
    var update: int32 = 0
    while (update < 4):
      var leaf: int32 = (checkout_id * 31 + update * 47 + update div 7) mod 16
      invalidation[leaf] = update + 1
      var lower: int32 = 16 + (checkout_id * 71 + update * 13) mod 640
      invalidation[lower] = update + 1
      var wave: int32 = 0
      var changed: int32 = 1
      while (changed > 0):
        changed = 0
        node_id = 1360
        while (node_id > 16):
          node_id = node_id - 1
          if (invalidation[node_id] < update + 1):
            var left: int32 = dependency_left[node_id]
            var right: int32 = dependency_right[node_id]
            if (invalidation[left] == update + 1 or invalidation[right] == update + 1):
              invalidation[node_id] = update + 1
              visited_pass[node_id] = wave + 1
              changed = changed + 1
        wave = wave + 1
      node_id = 0
      var duration: int32 = 0
      while (node_id < 1360):
        if (invalidation[node_id] == update + 1):
          var delay: int32 = 0
          if (node_id >= 16):
            var left: int32 = dependency_left[node_id]
            var right: int32 = dependency_right[node_id]
            if (invalidation[left] == update + 1):
              delay = schedule[left]
            if (invalidation[right] == update + 1 and schedule[right] > delay):
              delay = schedule[right]
          duration = delay + job_duration[node_id]
          schedule[node_id] = duration
          digest = mix(digest, 17 * duration + visited_pass[node_id])
          visited_pass[node_id] = 0
        node_id = node_id + 1
      digest = mix(digest, wave)
      update = update + 1
    checkout_id = checkout_id + 1
  return digest
