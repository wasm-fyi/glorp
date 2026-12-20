module main

__global (
    edge []int
    fail []int
    output []int
    queue []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Aho-Corasick matching over symbol streams with inherited suffix matches.
fn symbol(word int, offset int, dictionary int) int {
  return ((word / (offset + 1)) * 37 + (word % (offset + 3)) * 53 + offset * dictionary) % 16
}
@[export: 'benchmark']
fn benchmark() int {
    if edge.len == 0 {
        edge = []int{len: 16384, init: 0}
    }
    if fail.len == 0 {
        fail = []int{len: 1024, init: 0}
    }
    if output.len == 0 {
        output = []int{len: 1024, init: 0}
    }
    if queue.len == 0 {
        queue = []int{len: 1024, init: 0}
    }
  mut digest := 17
  mut dictionary := 0
  for dictionary < 16 {
    mut i := 0
    for i < 16384 {
      edge[i] = 0
      i = i + 1
    }
    i = 0
    for i < 1024 {
      fail[i] = 0
      output[i] = 0
      i = i + 1
    }
    mut nodes := 1
    mut word := 0
    for word < 96 {
      mut length := 2 + (word + dictionary) % 8
      mut pos := 0
      mut state := 0
      for pos < length {
        mut key := state * 16 + symbol(word, pos, dictionary)
        if edge[key] == 0 {
          edge[key] = nodes
          nodes = nodes + 1
        }
        state = edge[key]
        pos = pos + 1
      }
      output[state] = output[state] + word + 1
      word = word + 1
    }
    mut read := 0
    mut written := 0
    i = 0
    for i < 16 {
      if edge[i] != 0 {
        queue[written] = edge[i]
        written = written + 1
      }
      i = i + 1
    }
    for read < written {
      mut node := queue[read]
      read = read + 1
      i = 0
      for i < 16 {
        mut slot := node * 16 + i
        mut next := edge[slot]
        mut fallback := edge[fail[node] * 16 + i]
        if next == 0 {
          edge[slot] = fallback
        } else {
          fail[next] = fallback
          output[next] = output[next] + output[fallback]
          queue[written] = next
          written = written + 1
        }
        i = i + 1
      }
    }
    mut state := 0
    i = 0
    for i < 16384 {
      mut slot := i % 29
      mut word_2 := (i / 29 * 37 + dictionary * 13) % 96
      mut ch := ((i * 893 + (i / 7) * 71) / 13) % 16
      if slot < 2 + (word_2 + dictionary) % 8 {
        ch = symbol(word_2, slot, dictionary)
      }
      state = edge[state * 16 + ch]
      digest = mix(digest, output[state])
      i = i + 1
    }
    dictionary = dictionary + 1
  }
  return digest
}
