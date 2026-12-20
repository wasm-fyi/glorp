// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Replays tiled memory traffic through a four-way write-back cache with per-set tree pseudo-LRU.
///|
pub fn benchmark() -> Int {
  let tags : FixedArray[Int] = FixedArray::make(256, 0)
  let dirty : FixedArray[Int] = FixedArray::make(256, 0)
  let ages : FixedArray[Int] = FixedArray::make(64, 0)
  let mut digest = 17
  let mut trace_id = 0
  while (trace_id < 32) {
    let mut line = 0
    while (line < 256) {
      tags[line] = -1
      dirty[line] = 0
      line = line + 1
    }
    let mut set_id = 0
    while (set_id < 64) {
      ages[set_id] = 0
      set_id = set_id + 1
    }
    let mut misses = 0
    let mut flushes = 0
    let mut request = 0
    while (request < 12288) {
      let row = request / 192
      let col = request % 192
      let mut address = ((row % 12) * 193 + (col / 24) * 31 + trace_id * 17) * 64
      if (col % 7 < 3) {
        address = ((row * 97 + col * 83 + trace_id * 61) % 4096) * 64
      }
      let block = address / 64
      set_id = block % 64
      let tag = block / 64
      let based = 4 * set_id
      let mut selected = 4
      let mut way = 0
      while (way < 4) {
        if (tags[based + way] == tag) {
          selected = way
        }
        way = way + 1
      }
      let state = ages[set_id]
      let mut root_bit = state % 2
      let mut left_bit = (state / 2) % 2
      let mut right_bit = state / 4
      if (selected == 4) {
        misses = misses + 1
        selected = left_bit
        if (root_bit == 1) {
          selected = 2 + right_bit
        }
        way = 4
        while (way > 0) {
          way = way - 1
          if (tags[based + way] < 0) {
            selected = way
          }
        }
        line = based + selected
        flushes = flushes + dirty[line]
        tags[line] = tag
        dirty[line] = 0
      }
      line = based + selected
      if ((row + 3 * col + trace_id) % 13 < 4) {
        dirty[line] = 1
      }
      if (selected < 2) {
        root_bit = 1
        left_bit = 1 - selected
      } else {
        root_bit = 0
        right_bit = 3 - selected
      }
      ages[set_id] = root_bit + 2 * left_bit + 4 * right_bit
      if (request % 199 == 0) {
        digest = mix(digest, misses)
        digest = mix(digest, flushes)
      }
      request = request + 1
    }
    digest = mix(digest, misses)
    digest = mix(digest, flushes)
    trace_id = trace_id + 1
  }
  return digest
}
