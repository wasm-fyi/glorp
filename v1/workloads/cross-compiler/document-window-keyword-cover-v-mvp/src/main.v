module main

__global (
    terms []int
    required []int
    seen []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Locates shortest keyword-multiset windows in classified document blocks with streaming frequency updates.
@[export: 'benchmark']
fn benchmark() int {
    if terms.len == 0 {
        terms = []int{len: 2048, init: 0}
    }
    if required.len == 0 {
        required = []int{len: 64, init: 0}
    }
    if seen.len == 0 {
        seen = []int{len: 64, init: 0}
    }
  mut digest := 17
  mut volume := 0
  for volume < 26 {
    mut pos := 0
    for pos < 2048 {
      terms[pos] = (pos * 23 + (pos / 11) * 73 + volume * 19 + (pos / 91) * volume) % 64
      pos = pos + 1
    }
    mut request := 0
    for request < 80 {
      mut term := 0
      for term < 64 {
        required[term] = 0
        seen[term] = 0
        term = term + 1
      }
      mut remaining := 5 + request % 11
      mut size := remaining
      mut keyword := 0
      for keyword < size {
        term = (request * 137 + keyword * 71 + (keyword / 3) * 31 + volume * 97) % 64
        required[term] = required[term] + 1
        keyword = keyword + 1
      }
      mut left := 0
      mut right := 0
      mut best := 2049
      mut earliest := 2048
      for right < 2048 {
        term = terms[right]
        if seen[term] < required[term] {
          remaining = remaining - 1
        }
        seen[term] = seen[term] + 1
        for remaining == 0 {
          mut length := right - left + 1
          if length < best {
            best = length
            earliest = left
          }
          term = terms[left]
          seen[term] = seen[term] - 1
          if seen[term] < required[term] {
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
