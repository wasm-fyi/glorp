// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Greedy LZSS over a 256-byte window with 4..31 byte overlapping matches.
///|
pub fn benchmark() -> Int {
  let input : FixedArray[Int] = FixedArray::make(4096, 0)
  let output : FixedArray[Int] = FixedArray::make(4096, 0)
  let tokens : FixedArray[Int] = FixedArray::make(8192, 0)
  let mut digest = 17
  let mut batch = 0
  while (batch < 10) {
    let mut i = 0
    while (i < 4096) {
      let channel = (i / 19) % 6
      input[i] = ((i % 19) * 59 + channel * 41 + batch) % 251
      if (i % 277 < 11) {
        input[i] = (i * 199 + batch * 143) % 251
      }
      i = i + 1
    }
    i = 0
    let mut used = 0
    while (i < 4096) {
      let mut best = 3
      let mut offset = 0
      let mut distance = 1
      while (distance <= 256 && distance <= i) {
        if (input[i - distance] == input[i]) {
          let mut length = 1
          while (length < 31 && i + length < 4096 && input[i + length - distance] == input[i + length]) {
            length = length + 1
          }
          if (length > best) {
            best = length
            offset = distance
          }
        }
        distance = distance + 1
      }
      if (offset == 0) {
        tokens[used] = input[i]
        used = used + 1
        i = i + 1
      } else {
        tokens[used] = 256 + best
        tokens[used + 1] = offset
        used = used + 2
        i = i + best
      }
    }
    let mut pos = 0
    i = 0
    while (i < used) {
      let token = tokens[i]
      digest = mix(digest, token)
      i = i + 1
      if (token < 256) {
        output[pos] = token
        pos = pos + 1
      } else {
        let distance = tokens[i]
        digest = mix(digest, distance)
        i = i + 1
        let mut left = token - 256
        while (left > 0) {
          output[pos] = output[pos - distance]
          pos = pos + 1
          left = left - 1
        }
      }
    }
    if (pos != 4096) {
      return -1
    }
    i = 0
    while (i < pos) {
      if (output[i] != input[i]) {
        return -1
      }
      digest = mix(digest, output[i])
      i = i + 1
    }
    batch = batch + 1
  }
  return digest
}
