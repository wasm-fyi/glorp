// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Merges independently sorted log runs with a stable tournament tree and aggregates equal timestamp buckets.
///|
pub fn benchmark() -> Int {
  let run_key : FixedArray[Int] = FixedArray::make(4096, 0)
  let run_amount : FixedArray[Int] = FixedArray::make(4096, 0)
  let cursors : FixedArray[Int] = FixedArray::make(16, 0)
  let winners : FixedArray[Int] = FixedArray::make(32, 0)
  let mut digest = 17
  let mut day = 0
  while (day < 24) {
    let mut run_id = 0
    while (run_id < 16) {
      let mut timestamp = (run_id * 19 + day * 13) % 59
      let mut index = 0
      while (index < 256) {
        timestamp = timestamp + (run_id * 37 + index * 97 + day * 71 + (index / 19) * 13) % 9
        let offset = run_id * 256 + index
        run_key[offset] = timestamp
        run_amount[offset] = (run_id * 19 + index * 23 + day * 17) % 101 + 1
        index = index + 1
      }
      cursors[run_id] = 0
      winners[16 + run_id] = run_id
      run_id = run_id + 1
    }
    let mut node_id = 15
    while (node_id > 0) {
      let left = winners[2 * node_id]
      let right = winners[2 * node_id + 1]
      let mut candidate = right
      if (run_key[256 * left] <= run_key[256 * right]) {
        candidate = left
      }
      winners[node_id] = candidate
      node_id = node_id - 1
    }
    let mut last_key = 16384
    let mut quantity = 0
    let mut input_count = 0
    while (input_count < 4096) {
      run_id = winners[1]
      let cursor = cursors[run_id]
      let offset = run_id * 256 + cursor
      let key = run_key[offset]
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
      while (node_id > 0) {
        let left = winners[2 * node_id]
        let right = winners[2 * node_id + 1]
        let mut left_key = 16384
        let mut right_key = 16384
        let mut front = cursors[left]
        if (front < 256) {
          left_key = run_key[256 * left + front]
        }
        front = cursors[right]
        if (front < 256) {
          right_key = run_key[256 * right + front]
        }
        let mut candidate = right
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
