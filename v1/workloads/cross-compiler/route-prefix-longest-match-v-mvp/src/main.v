module main

__global (
    branch_zero []int
    branch_one []int
    gateway []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Indexes deterministic gateway prefix tables and resolves destination addresses to the longest installed prefix.
@[export: 'benchmark']
fn benchmark() int {
    if branch_zero.len == 0 {
        branch_zero = []int{len: 8192, init: 0}
    }
    if branch_one.len == 0 {
        branch_one = []int{len: 8192, init: 0}
    }
    if gateway.len == 0 {
        gateway = []int{len: 8192, init: 0}
    }
  mut digest := 17
  mut zone := 0
  for zone < 32 {
    mut index := 0
    for index < 8192 {
      branch_zero[index] = 0
      branch_one[index] = 0
      gateway[index] = 0
      index = index + 1
    }
    mut next_node := 2
    mut entry_id := 0
    for entry_id < 432 {
      mut address := (entry_id * 9337 + (entry_id / 17) * 9871 + zone * 9677) % 65536
      mut length := 3 + (entry_id * 37 + (entry_id / 23) * 19 + zone * 13) % 14
      mut cursor := 1
      mut power := 32768
      mut depth := 0
      for depth < length {
        mut bit := (address / power) % 2
        mut child := branch_zero[cursor]
        if bit == 1 {
          child = branch_one[cursor]
        }
        if child == 0 {
          child = next_node
          next_node = next_node + 1
          if bit == 0 {
            branch_zero[cursor] = child
          } else {
            branch_one[cursor] = child
          }
        }
        cursor = child
        power = power / 2
        depth = depth + 1
      }
      gateway[cursor] = 1 + (entry_id * 113 + zone * 71) % 251
      entry_id = entry_id + 1
    }
    mut query_id := 0
    for query_id < 3072 {
      mut address := (query_id * 9311 + (query_id / 19) * 673 + zone * 397) % 65536
      mut depth := 0
      mut cursor := 1
      mut power := 32768
      mut selected := 0
      mut longest := 0
      for cursor > 0 && depth < 16 {
        mut bit := (address / power) % 2
        if bit == 0 {
          cursor = branch_zero[cursor]
        } else {
          cursor = branch_one[cursor]
        }
        depth = depth + 1
        if cursor > 0 {
          if gateway[cursor] > 0 {
            selected = gateway[cursor]
            longest = depth
          }
        }
        power = power / 2
      }
      digest = mix(digest, selected * 32 + longest)
      query_id = query_id + 1
    }
    zone = zone + 1
  }
  return digest
}
