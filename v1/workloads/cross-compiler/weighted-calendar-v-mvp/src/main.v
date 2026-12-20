module main

__global (
    start []int
    finish []int
    reward []int
    prev []int
    optimum []int
    take []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Stable sort, binary-search predecessor index, DP and optimal job reconstruction.
@[export: 'benchmark']
fn benchmark() int {
    if start.len == 0 {
        start = []int{len: 384, init: 0}
    }
    if finish.len == 0 {
        finish = []int{len: 384, init: 0}
    }
    if reward.len == 0 {
        reward = []int{len: 384, init: 0}
    }
    if prev.len == 0 {
        prev = []int{len: 384, init: 0}
    }
    if optimum.len == 0 {
        optimum = []int{len: 385, init: 0}
    }
    if take.len == 0 {
        take = []int{len: 384, init: 0}
    }
  mut digest := 17
  mut calendar := 0
  for calendar < 60 {
    mut i := 0
    for i < 384 {
      mut s := (i * 941 + (i / 17) * 53 + calendar * 829) % 4096
      mut e := s + (i * i + calendar * 23) % 127 + 1
      mut w := (i * 127 + calendar * (i % 19)) % 281 + 1
      mut j := i
      for j > 0 && finish[j - 1] > e {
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
    for i < 384 {
      mut lo := 0
      mut hi := i
      for lo < hi {
        mut mid := (lo + hi) / 2
        if finish[mid] <= start[i] {
          lo = mid + 1
        } else {
          hi = mid
        }
      }
      prev[i] = lo
      mut gain := reward[i] + optimum[lo]
      take[i] = 0
      optimum[i + 1] = optimum[i]
      if gain > optimum[i] {
        take[i] = 1
        optimum[i + 1] = gain
      }
      i = i + 1
    }
    i = 384
    digest = mix(digest, optimum[i])
    for i > 0 {
      mut j := i - 1
      if take[j] != 0 {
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
