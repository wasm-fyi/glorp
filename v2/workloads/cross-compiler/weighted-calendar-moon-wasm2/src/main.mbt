// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Stable sort, binary-search predecessor index, DP and optimal job reconstruction.
///|
pub fn benchmark() -> Int {
  let start : FixedArray[Int] = FixedArray::make(384, 0)
  let finish : FixedArray[Int] = FixedArray::make(384, 0)
  let reward : FixedArray[Int] = FixedArray::make(384, 0)
  let prev : FixedArray[Int] = FixedArray::make(384, 0)
  let optimum : FixedArray[Int] = FixedArray::make(385, 0)
  let take : FixedArray[Int] = FixedArray::make(384, 0)
  let mut digest = 17
  let mut calendar = 0
  while (calendar < 60) {
    let mut i = 0
    while (i < 384) {
      let s = (i * 941 + (i / 17) * 53 + calendar * 829) % 4096
      let e = s + (i * i + calendar * 23) % 127 + 1
      let w = (i * 127 + calendar * (i % 19)) % 281 + 1
      let mut j = i
      while (j > 0 && finish[j - 1] > e) {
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
    while (i < 384) {
      let mut lo = 0
      let mut hi = i
      while (lo < hi) {
        let mid = (lo + hi) / 2
        if (finish[mid] <= start[i]) {
          lo = mid + 1
        } else {
          hi = mid
        }
      }
      prev[i] = lo
      let gain = reward[i] + optimum[lo]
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
    while (i > 0) {
      let j = i - 1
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
