module main

__global (
    consumers []int
    edge_next []int
    head_out []int
    indegree []int
    earliest []int
    durations []int
    pending []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Resolves render-pass prerequisites into execution order and computes the resource graph critical path.
@[export: 'benchmark']
fn benchmark() int {
    if consumers.len == 0 {
        consumers = []int{len: 3072, init: 0}
    }
    if edge_next.len == 0 {
        edge_next = []int{len: 3072, init: 0}
    }
    if head_out.len == 0 {
        head_out = []int{len: 1024, init: 0}
    }
    if indegree.len == 0 {
        indegree = []int{len: 1024, init: 0}
    }
    if earliest.len == 0 {
        earliest = []int{len: 1024, init: 0}
    }
    if durations.len == 0 {
        durations = []int{len: 1024, init: 0}
    }
    if pending.len == 0 {
        pending = []int{len: 1024, init: 0}
    }
  mut digest := 17
  mut scene := 0
  for scene < 32 {
    mut pass_id := 0
    for pass_id < 1024 {
      head_out[pass_id] = 0
      indegree[pass_id] = 0
      earliest[pass_id] = 0
      durations[pass_id] = 1 + (pass_id * 19 + (pass_id / 17) * 31 + scene * 13) % 57
      pass_id = pass_id + 1
    }
    mut edge := 0
    pass_id = 1
    for pass_id < 1024 {
      mut count := 1 + (pass_id * 31 + scene * 11) % 3
      mut j := 0
      for j < count {
        mut producer := (pass_id * (19 + j) + scene * (13 + j * 19) + (pass_id / 31) * 11) % pass_id
        consumers[edge] = pass_id
        edge_next[edge] = head_out[producer]
        head_out[producer] = edge + 1
        indegree[pass_id] = indegree[pass_id] + 1
        edge = edge + 1
        j = j + 1
      }
      pass_id = pass_id + 1
    }
    mut read_index := 0
    mut write_index := 1
    pending[0] = 0
    for read_index < write_index {
      pass_id = pending[read_index]
      edge = head_out[pass_id]
      mut finish := earliest[pass_id] + durations[pass_id]
      for edge > 0 {
        mut consumer := consumers[edge - 1]
        if finish > earliest[consumer] {
          earliest[consumer] = finish
        }
        indegree[consumer] = indegree[consumer] - 1
        if indegree[consumer] == 0 {
          pending[write_index] = consumer
          write_index = write_index + 1
        }
        edge = edge_next[edge - 1]
      }
      read_index = read_index + 1
    }
    pass_id = 0
    for pass_id < 1024 {
      digest = mix(digest, earliest[pass_id])
      pass_id = pass_id + 1
    }
    digest = mix(digest, write_index)
    scene = scene + 1
  }
  return digest
}
