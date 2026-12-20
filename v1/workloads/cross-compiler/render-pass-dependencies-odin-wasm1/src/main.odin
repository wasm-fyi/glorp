package main

consumers: [3072]i32
edge_next: [3072]i32
head_out: [1024]i32
indegree: [1024]i32
earliest: [1024]i32
durations: [1024]i32
pending: [1024]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Resolves render-pass prerequisites into execution order and computes the resource graph critical path.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  scene: i32 = 0
  for (scene < 32) {
    pass_id: i32 = 0
    for (pass_id < 1024) {
      head_out[pass_id] = 0
      indegree[pass_id] = 0
      earliest[pass_id] = 0
      durations[pass_id] = 1 + (pass_id * 19 + (pass_id / 17) * 31 + scene * 13) % 57
      pass_id = pass_id + 1
    }
    edge: i32 = 0
    pass_id = 1
    for (pass_id < 1024) {
      count: i32 = 1 + (pass_id * 31 + scene * 11) % 3
      j: i32 = 0
      for (j < count) {
        producer: i32 = (pass_id * (19 + j) + scene * (13 + j * 19) + (pass_id / 31) * 11) % pass_id
        consumers[edge] = pass_id
        edge_next[edge] = head_out[producer]
        head_out[producer] = edge + 1
        indegree[pass_id] = indegree[pass_id] + 1
        edge = edge + 1
        j = j + 1
      }
      pass_id = pass_id + 1
    }
    read_index: i32 = 0
    write_index: i32 = 1
    pending[0] = 0
    for (read_index < write_index) {
      pass_id = pending[read_index]
      edge = head_out[pass_id]
      finish: i32 = earliest[pass_id] + durations[pass_id]
      for (edge > 0) {
        consumer: i32 = consumers[edge - 1]
        if (finish > earliest[consumer]) {
          earliest[consumer] = finish
        }
        indegree[consumer] = indegree[consumer] - 1
        if (indegree[consumer] == 0) {
          pending[write_index] = consumer
          write_index = write_index + 1
        }
        edge = edge_next[edge - 1]
      }
      read_index = read_index + 1
    }
    pass_id = 0
    for (pass_id < 1024) {
      digest = mix(digest, earliest[pass_id])
      pass_id = pass_id + 1
    }
    digest = mix(digest, write_index)
    scene = scene + 1
  }
  return digest
}
