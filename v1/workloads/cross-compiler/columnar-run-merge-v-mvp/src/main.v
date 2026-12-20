module main

__global (
    run_key []int
    run_amount []int
    cursors []int
    winners []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Merges independently sorted log runs with a stable tournament tree and aggregates equal timestamp buckets.
@[export: 'benchmark']
fn benchmark() int {
    if run_key.len == 0 {
        run_key = []int{len: 4096, init: 0}
    }
    if run_amount.len == 0 {
        run_amount = []int{len: 4096, init: 0}
    }
    if cursors.len == 0 {
        cursors = []int{len: 16, init: 0}
    }
    if winners.len == 0 {
        winners = []int{len: 32, init: 0}
    }
  mut digest := 17
  mut day := 0
  for day < 24 {
    mut run_id := 0
    for run_id < 16 {
      mut timestamp := (run_id * 19 + day * 13) % 59
      mut index := 0
      for index < 256 {
        timestamp = timestamp + (run_id * 37 + index * 97 + day * 71 + (index / 19) * 13) % 9
        mut offset := run_id * 256 + index
        run_key[offset] = timestamp
        run_amount[offset] = (run_id * 19 + index * 23 + day * 17) % 101 + 1
        index = index + 1
      }
      cursors[run_id] = 0
      winners[16 + run_id] = run_id
      run_id = run_id + 1
    }
    mut node_id := 15
    for node_id > 0 {
      mut left := winners[2 * node_id]
      mut right := winners[2 * node_id + 1]
      mut candidate := right
      if run_key[256 * left] <= run_key[256 * right] {
        candidate = left
      }
      winners[node_id] = candidate
      node_id = node_id - 1
    }
    mut last_key := 16384
    mut quantity := 0
    mut input_count := 0
    for input_count < 4096 {
      run_id = winners[1]
      mut cursor := cursors[run_id]
      mut offset := run_id * 256 + cursor
      mut key := run_key[offset]
      if key != last_key {
        if quantity > 0 {
          digest = mix(digest, last_key)
          digest = mix(digest, quantity)
        }
        last_key = key
        quantity = 0
      }
      quantity = quantity + run_amount[offset]
      digest = mix(digest, run_id)
      cursors[run_id] = cursor + 1
      node_id = (16 + run_id) / 2
      for node_id > 0 {
        mut left := winners[2 * node_id]
        mut right := winners[2 * node_id + 1]
        mut left_key := 16384
        mut right_key := 16384
        mut front := cursors[left]
        if front < 256 {
          left_key = run_key[256 * left + front]
        }
        front = cursors[right]
        if front < 256 {
          right_key = run_key[256 * right + front]
        }
        mut candidate := right
        if left_key <= right_key {
          candidate = left
        }
        winners[node_id] = candidate
        node_id = node_id / 2
      }
      input_count = input_count + 1
    }
    digest = mix(digest, last_key)
    digest = mix(digest, quantity)
    day = day + 1
  }
  return digest
}
