package main

input: [4096]i32
output: [4096]i32
tokens: [8192]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Greedy LZSS over a 256-byte window with 4..31 byte overlapping matches.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  batch: i32 = 0
  for (batch < 10) {
    i: i32 = 0
    for (i < 4096) {
      channel: i32 = (i / 19) % 6
      input[i] = ((i % 19) * 59 + channel * 41 + batch) % 251
      if (i % 277 < 11) {
        input[i] = (i * 199 + batch * 143) % 251
      }
      i = i + 1
    }
    i = 0
    used: i32 = 0
    for (i < 4096) {
      best: i32 = 3
      offset: i32 = 0
      distance: i32 = 1
      for (distance <= 256 && distance <= i) {
        if (input[i - distance] == input[i]) {
          length: i32 = 1
          for (length < 31 && i + length < 4096 && input[i + length - distance] == input[i + length]) {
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
    pos: i32 = 0
    i = 0
    for (i < used) {
      token: i32 = tokens[i]
      digest = mix(digest, token)
      i = i + 1
      if (token < 256) {
        output[pos] = token
        pos = pos + 1
      } else {
        distance: i32 = tokens[i]
        digest = mix(digest, distance)
        i = i + 1
        left: i32 = token - 256
        for (left > 0) {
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
    for (i < pos) {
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
