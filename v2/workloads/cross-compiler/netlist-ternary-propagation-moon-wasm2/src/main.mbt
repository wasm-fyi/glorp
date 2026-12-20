// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Propagates ternary test_value patterns across combinational netlists and records changed outputs at successive vectors.
///|
pub fn benchmark() -> Int {
  let node_a : FixedArray[Int] = FixedArray::make(768, 0)
  let node_b : FixedArray[Int] = FixedArray::make(768, 0)
  let gate_kind : FixedArray[Int] = FixedArray::make(768, 0)
  let levels : FixedArray[Int] = FixedArray::make(768, 0)
  let previous : FixedArray[Int] = FixedArray::make(768, 0)
  let mut digest = 17
  let mut board = 0
  while (board < 24) {
    let mut node_id = 0
    while (node_id < 768) {
      previous[node_id] = 2
      if (node_id >= 32) {
        node_a[node_id] = (node_id * 17 + (node_id / 31) * 73 + board * 19) % node_id
        node_b[node_id] = (node_id * 71 + (node_id / 17) * 31 + board * 43) % node_id
        gate_kind[node_id] = (node_id * 17 + board * 13) % 5
      }
      node_id = node_id + 1
    }
    let mut pattern = 0
    while (pattern < 96) {
      node_id = 0
      while (node_id < 32) {
        let seed = (node_id * 13 + pattern * (31 + node_id % 7) + board * 19) % 43
        levels[node_id] = seed % 2
        if (seed < 7) {
          levels[node_id] = 2
        }
        node_id = node_id + 1
      }
      while (node_id < 768) {
        let i = node_a[node_id]
        let j = node_b[node_id]
        let a = levels[i]
        let b = levels[j]
        let op = gate_kind[node_id]
        let mut value = 2
        if (op == 0) {
          if (a == 0 || b == 0) {
            value = 0
          } else if (a == 1 && b == 1) {
            value = 1
          }
        } else if (op == 1) {
          if (a == 1 || b == 1) {
            value = 1
          } else if (a == 0 && b == 0) {
            value = 0
          }
        } else if (op == 2) {
          if (a < 2 && b < 2) {
            value = (a + b) % 2
          }
        } else if (op == 3) {
          if (a < 2) {
            value = 1 - a
          }
        } else {
          if (a == b) {
            value = a
          }
        }
        levels[node_id] = value
        if (node_id >= 704 && value != previous[node_id]) {
          digest = mix(digest, node_id * 3 + value)
        }
        previous[node_id] = value
        node_id = node_id + 1
      }
      digest = mix(digest, pattern)
      pattern = pattern + 1
    }
    board = board + 1
  }
  return digest
}
