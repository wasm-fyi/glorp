package main

terms: [2048]i32
required: [64]i32
seen: [64]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Locates shortest keyword-multiset windows in classified document blocks with streaming frequency updates.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  volume: i32 = 0
  for (volume < 26) {
    pos: i32 = 0
    for (pos < 2048) {
      terms[pos] = (pos * 23 + (pos / 11) * 73 + volume * 19 + (pos / 91) * volume) % 64
      pos = pos + 1
    }
    request: i32 = 0
    for (request < 80) {
      term: i32 = 0
      for (term < 64) {
        required[term] = 0
        seen[term] = 0
        term = term + 1
      }
      remaining: i32 = 5 + request % 11
      size: i32 = remaining
      keyword: i32 = 0
      for (keyword < size) {
        term = (request * 137 + keyword * 71 + (keyword / 3) * 31 + volume * 97) % 64
        required[term] = required[term] + 1
        keyword = keyword + 1
      }
      left: i32 = 0
      right: i32 = 0
      best: i32 = 2049
      earliest: i32 = 2048
      for (right < 2048) {
        term = terms[right]
        if (seen[term] < required[term]) {
          remaining = remaining - 1
        }
        seen[term] = seen[term] + 1
        for (remaining == 0) {
          length: i32 = right - left + 1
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
