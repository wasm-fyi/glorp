package main

start: [384]i32
finish: [384]i32
reward: [384]i32
prev: [384]i32
optimum: [385]i32
take: [384]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Stable sort, binary-search predecessor index, DP and optimal job reconstruction.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  calendar: i32 = 0
  for (calendar < 60) {
    i: i32 = 0
    for (i < 384) {
      s: i32 = (i * 941 + (i / 17) * 53 + calendar * 829) % 4096
      e: i32 = s + (i * i + calendar * 23) % 127 + 1
      w: i32 = (i * 127 + calendar * (i % 19)) % 281 + 1
      j: i32 = i
      for (j > 0 && finish[j - 1] > e) {
        finish[j] = finish[j - 1]
        reward[j] = reward[j - 1]
        start[j] = start[j - 1]
        j = j - 1
      }
      finish[j] = e
      reward[j] = w
      start[j] = s
      i = i + 1
    }
    optimum[0] = 0
    i = 0
    for (i < 384) {
      lo: i32 = 0
      hi: i32 = i
      for (lo < hi) {
        mid: i32 = (lo + hi) / 2
        if (finish[mid] <= start[i]) {
          lo = mid + 1
        } else {
          hi = mid
        }
      }
      prev[i] = lo
      gain: i32 = reward[i] + optimum[lo]
      take[i] = 0
      optimum[i + 1] = optimum[i]
      if (gain > optimum[i]) {
        take[i] = 1
        optimum[i + 1] = gain
      }
      i = i + 1
    }
    i = 384
    digest = mix(digest, optimum[i])
    for (i > 0) {
      j: i32 = i - 1
      if (take[j] != 0) {
        digest = mix(digest, start[j])
        digest = mix(digest, finish[j])
        i = prev[j]
      } else {
        i = j
      }
    }
    calendar = calendar + 1
  }
  return digest
}
