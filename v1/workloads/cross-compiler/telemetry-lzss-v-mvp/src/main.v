module main

__global (
    input []int
    output []int
    tokens []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Greedy LZSS over a 256-byte window with 4..31 byte overlapping matches.
@[export: 'benchmark']
fn benchmark() int {
    if input.len == 0 {
        input = []int{len: 4096, init: 0}
    }
    if output.len == 0 {
        output = []int{len: 4096, init: 0}
    }
    if tokens.len == 0 {
        tokens = []int{len: 8192, init: 0}
    }
  mut digest := 17
  mut batch := 0
  for batch < 10 {
    mut i := 0
    for i < 4096 {
      mut channel := (i / 19) % 6
      input[i] = ((i % 19) * 59 + channel * 41 + batch) % 251
      if i % 277 < 11 {
        input[i] = (i * 199 + batch * 143) % 251
      }
      i = i + 1
    }
    i = 0
    mut used := 0
    for i < 4096 {
      mut best := 3
      mut offset := 0
      mut distance := 1
      for distance <= 256 && distance <= i {
        if input[i - distance] == input[i] {
          mut length := 1
          for length < 31 && i + length < 4096 && input[i + length - distance] == input[i + length] {
            length = length + 1
          }
          if length > best {
            best = length
            offset = distance
          }
        }
        distance = distance + 1
      }
      if offset == 0 {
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
    mut pos := 0
    i = 0
    for i < used {
      mut token := tokens[i]
      digest = mix(digest, token)
      i = i + 1
      if token < 256 {
        output[pos] = token
        pos = pos + 1
      } else {
        mut distance := tokens[i]
        digest = mix(digest, distance)
        i = i + 1
        mut left := token - 256
        for left > 0 {
          output[pos] = output[pos - distance]
          pos = pos + 1
          left = left - 1
        }
      }
    }
    if pos != 4096 {
      return -1
    }
    i = 0
    for i < pos {
      if output[i] != input[i] {
        return -1
      }
      digest = mix(digest, output[i])
      i = i + 1
    }
    batch = batch + 1
  }
  return digest
}
