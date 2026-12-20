// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Builds a suffix automaton for symbolized document blocks and checks streaming substring membership.
///|
pub fn benchmark() -> Int {
  let trans : FixedArray[Int] = FixedArray::make(24576, 0)
  let links : FixedArray[Int] = FixedArray::make(3072, 0)
  let lengths : FixedArray[Int] = FixedArray::make(3072, 0)
  let mut digest = 17
  let mut document = 0
  while (document < 26) {
    let mut i = 0
    while (i < 24576) {
      trans[i] = 0
      i = i + 1
    }
    links[1] = 0
    lengths[1] = 0
    let mut used = 2
    let mut last = 1
    let mut pos = 0
    while (pos < 1440) {
      let symbol = (pos * 31 + (pos / 13) * 19 + document * (pos % 37)) % 8
      let fresh = used
      used = used + 1
      lengths[fresh] = lengths[last] + 1
      let mut cursor = last
      let mut updating = 1
      while (cursor > 0 && updating > 0) {
        let edge = 8 * cursor + symbol
        if (trans[edge] == 0) {
          trans[edge] = fresh
          cursor = links[cursor]
        } else {
          updating = 0
        }
      }
      if (cursor == 0) {
        links[fresh] = 1
      } else {
        let target = trans[8 * cursor + symbol]
        if (lengths[cursor] + 1 == lengths[target]) {
          links[fresh] = target
        } else {
          let copy = used
          used = used + 1
          lengths[copy] = lengths[cursor] + 1
          links[copy] = links[target]
          i = 0
          while (i < 8) {
            trans[8 * copy + i] = trans[8 * target + i]
            i = i + 1
          }
          updating = 1
          while (cursor > 0 && updating > 0) {
            let edge = 8 * cursor + symbol
            if (trans[edge] == target) {
              trans[edge] = copy
              cursor = links[cursor]
            } else {
              updating = 0
            }
          }
          links[target] = copy
          links[fresh] = copy
        }
      }
      last = fresh
      pos = pos + 1
    }
    let mut query_id = 0
    while (query_id < 512) {
      let origin = (query_id * 71 + document * 29) % 1384
      let size = 3 + (query_id * 31 + document * 21) % 53
      let mut state = 1
      let mut matched = 0
      while (matched < size && state > 0) {
        pos = origin + matched
        let mut symbol = (pos * 31 + (pos / 13) * 19 + document * (pos % 37)) % 8
        if (query_id % 3 == 0 && matched == size / 2) {
          symbol = (symbol + 3) % 8
        }
        state = trans[8 * state + symbol]
        if (state > 0) {
          matched = matched + 1
        }
      }
      digest = mix(digest, matched)
      query_id = query_id + 1
    }
    document = document + 1
  }
  return digest
}
