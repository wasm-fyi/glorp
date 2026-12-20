package main

edge: [16384]i32
fail: [1024]i32
output: [1024]i32
queue: [1024]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Aho-Corasick matching over symbol streams with inherited suffix matches.
symbol :: proc "contextless" (word: i32, offset: i32, dictionary: i32) -> i32 {
  return ((word / (offset + 1)) * 37 + (word % (offset + 3)) * 53 + offset * dictionary) % 16
}
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  dictionary: i32 = 0
  for (dictionary < 16) {
    i: i32 = 0
    for (i < 16384) {
      edge[i] = 0
      i = i + 1
    }
    i = 0
    for (i < 1024) {
      fail[i] = 0
      output[i] = 0
      i = i + 1
    }
    nodes: i32 = 1
    word: i32 = 0
    for (word < 96) {
      length: i32 = 2 + (word + dictionary) % 8
      pos: i32 = 0
      state: i32 = 0
      for (pos < length) {
        key: i32 = state * 16 + symbol(word, pos, dictionary)
        if (edge[key] == 0) {
          edge[key] = nodes
          nodes = nodes + 1
        }
        state = edge[key]
        pos = pos + 1
      }
      output[state] = output[state] + word + 1
      word = word + 1
    }
    read: i32 = 0
    written: i32 = 0
    i = 0
    for (i < 16) {
      if (edge[i] != 0) {
        queue[written] = edge[i]
        written = written + 1
      }
      i = i + 1
    }
    for (read < written) {
      node: i32 = queue[read]
      read = read + 1
      i = 0
      for (i < 16) {
        slot: i32 = node * 16 + i
        next: i32 = edge[slot]
        fallback: i32 = edge[fail[node] * 16 + i]
        if (next == 0) {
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
    state: i32 = 0
    i = 0
    for (i < 16384) {
      slot: i32 = i % 29
      word: i32 = (i / 29 * 37 + dictionary * 13) % 96
      ch: i32 = ((i * 893 + (i / 7) * 71) / 13) % 16
      if (slot < 2 + (word + dictionary) % 8) {
        ch = symbol(word, slot, dictionary)
      }
      state = edge[state * 16 + ch]
      digest = mix(digest, output[state])
      i = i + 1
    }
    dictionary = dictionary + 1
  }
  return digest
}
