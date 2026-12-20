package main

run_key: [4096]i32
run_amount: [4096]i32
cursors: [16]i32
winners: [32]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Merges independently sorted log runs with a stable tournament tree and aggregates equal timestamp buckets.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  day: i32 = 0
  for (day < 24) {
    run_id: i32 = 0
    for (run_id < 16) {
      timestamp: i32 = (run_id * 19 + day * 13) % 59
      index: i32 = 0
      for (index < 256) {
        timestamp = timestamp + (run_id * 37 + index * 97 + day * 71 + (index / 19) * 13) % 9
        offset: i32 = run_id * 256 + index
        run_key[offset] = timestamp
        run_amount[offset] = (run_id * 19 + index * 23 + day * 17) % 101 + 1
        index = index + 1
      }
      cursors[run_id] = 0
      winners[16 + run_id] = run_id
      run_id = run_id + 1
    }
    node_id: i32 = 15
    for (node_id > 0) {
      left: i32 = winners[2 * node_id]
      right: i32 = winners[2 * node_id + 1]
      candidate: i32 = right
      if (run_key[256 * left] <= run_key[256 * right]) {
        candidate = left
      }
      winners[node_id] = candidate
      node_id = node_id - 1
    }
    last_key: i32 = 16384
    quantity: i32 = 0
    input_count: i32 = 0
    for (input_count < 4096) {
      run_id = winners[1]
      cursor: i32 = cursors[run_id]
      offset: i32 = run_id * 256 + cursor
      key: i32 = run_key[offset]
      if (key != last_key) {
        if (quantity > 0) {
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
      for (node_id > 0) {
        left: i32 = winners[2 * node_id]
        right: i32 = winners[2 * node_id + 1]
        left_key: i32 = 16384
        right_key: i32 = 16384
        front: i32 = cursors[left]
        if (front < 256) {
          left_key = run_key[256 * left + front]
        }
        front = cursors[right]
        if (front < 256) {
          right_key = run_key[256 * right + front]
        }
        candidate: i32 = right
        if (left_key <= right_key) {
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
