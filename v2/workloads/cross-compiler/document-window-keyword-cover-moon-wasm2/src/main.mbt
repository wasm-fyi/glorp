// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Locates shortest keyword-multiset windows in classified document blocks with streaming frequency updates.
///|
pub fn benchmark() -> Int {
  let terms : FixedArray[Int] = FixedArray::make(2048, 0)
  let required : FixedArray[Int] = FixedArray::make(64, 0)
  let seen : FixedArray[Int] = FixedArray::make(64, 0)
  let mut digest = 17
  let mut volume = 0
  while (volume < 26) {
    let mut pos = 0
    while (pos < 2048) {
      terms[pos] = (pos * 23 + (pos / 11) * 73 + volume * 19 + (pos / 91) * volume) % 64
      pos = pos + 1
    }
    let mut request = 0
    while (request < 80) {
      let mut term = 0
      while (term < 64) {
        required[term] = 0
        seen[term] = 0
        term = term + 1
      }
      let mut remaining = 5 + request % 11
      let size = remaining
      let mut keyword = 0
      while (keyword < size) {
        term = (request * 137 + keyword * 71 + (keyword / 3) * 31 + volume * 97) % 64
        required[term] = required[term] + 1
        keyword = keyword + 1
      }
      let mut left = 0
      let mut right = 0
      let mut best = 2049
      let mut earliest = 2048
      while (right < 2048) {
        term = terms[right]
        if (seen[term] < required[term]) {
          remaining = remaining - 1
        }
        seen[term] = seen[term] + 1
        while (remaining == 0) {
          let length = right - left + 1
          if (length < best) {
            best = length
            earliest = left
          }
          term = terms[left]
          seen[term] = seen[term] - 1
          if (seen[term] < required[term]) {
            remaining = remaining + 1
          }
          left = left + 1
        }
        right = right + 1
      }
      digest = mix(digest, earliest)
      digest = mix(digest, best)
      request = request + 1
    }
    volume = volume + 1
  }
  return digest
}
