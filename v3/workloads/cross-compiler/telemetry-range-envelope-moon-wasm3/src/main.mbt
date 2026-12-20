// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Maintains segment-tree minima and maxima for streaming sensor corrections and interval alarm queries.
///|
pub fn benchmark() -> Int {
  let floor_tree : FixedArray[Int] = FixedArray::make(4096, 0)
  let ceil_tree : FixedArray[Int] = FixedArray::make(4096, 0)
  let mut digest = 17
  let mut station = 0
  while (station < 28) {
    let mut pos = 0
    while (pos < 2048) {
      let value = (pos * 113 + (pos / 31) * 73 + station * 19) % 2048
      floor_tree[pos + 2048] = value
      ceil_tree[pos + 2048] = value
      pos = pos + 1
    }
    pos = 2047
    while (pos > 0) {
      let mut lo = floor_tree[2 * pos]
      let mut hi = ceil_tree[2 * pos]
      if (floor_tree[2 * pos + 1] < lo) {
        lo = floor_tree[2 * pos + 1]
      }
      if (ceil_tree[2 * pos + 1] > hi) {
        hi = ceil_tree[2 * pos + 1]
      }
      floor_tree[pos] = lo
      ceil_tree[pos] = hi
      pos = pos - 1
    }
    let mut operation = 0
    while (operation < 4096) {
      if (operation % 3 == 0) {
        pos = 2048 + (operation * 73 + station * 19) % 2048
        let value = (operation * 29 + station * 131 + (operation / 13) * 337) % 2048
        floor_tree[pos] = value
        ceil_tree[pos] = value
        pos = pos / 2
        while (pos > 0) {
          let mut lo = floor_tree[2 * pos]
          let mut hi = ceil_tree[2 * pos]
          if (floor_tree[2 * pos + 1] < lo) {
            lo = floor_tree[2 * pos + 1]
          }
          if (ceil_tree[2 * pos + 1] > hi) {
            hi = ceil_tree[2 * pos + 1]
          }
          floor_tree[pos] = lo
          ceil_tree[pos] = hi
          pos = pos / 2
        }
      } else {
        let mut left = (operation * 79 + station * 89 + (operation / 17) * 189) % 1976
        let mut right = left + 2 + (operation * 13 + station * 17) % 71
        left = left + 2048
        right = right + 2048
        let mut low = 2048
        let mut high = 0
        while (left < right) {
          if (left % 2 == 1) {
            if (floor_tree[left] < low) {
              low = floor_tree[left]
            }
            if (ceil_tree[left] > high) {
              high = ceil_tree[left]
            }
            left = left + 1
          }
          if (right % 2 == 1) {
            right = right - 1
            if (floor_tree[right] < low) {
              low = floor_tree[right]
            }
            if (ceil_tree[right] > high) {
              high = ceil_tree[right]
            }
          }
          left = left / 2
          right = right / 2
        }
        digest = mix(digest, high)
        digest = mix(digest, low)
      }
      operation = operation + 1
    }
    station = station + 1
  }
  return digest
}
