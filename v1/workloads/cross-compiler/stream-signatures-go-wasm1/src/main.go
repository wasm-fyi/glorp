package main

var edge [16384]int32
var fail [1024]int32
var output [1024]int32
var queue [1024]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Aho-Corasick matching over symbol streams with inherited suffix matches.
func symbol(word int32, offset int32, dictionary int32) int32 {
  return ((word / (offset + 1)) * 37 + (word % (offset + 3)) * 53 + offset * dictionary) % 16
}
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var dictionary int32 = 0
  for (dictionary < 16) {
    var i int32 = 0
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
    var nodes int32 = 1
    var word int32 = 0
    for (word < 96) {
      var length int32 = 2 + (word + dictionary) % 8
      var pos int32 = 0
      var state int32 = 0
      for (pos < length) {
        var key int32 = state * 16 + symbol(word, pos, dictionary)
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
    var read int32 = 0
    var written int32 = 0
    i = 0
    for (i < 16) {
      if (edge[i] != 0) {
        queue[written] = edge[i]
        written = written + 1
      }
      i = i + 1
    }
    for (read < written) {
      var node int32 = queue[read]
      read = read + 1
      i = 0
      for (i < 16) {
        var slot int32 = node * 16 + i
        var next int32 = edge[slot]
        var fallback int32 = edge[fail[node] * 16 + i]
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
    var state int32 = 0
    i = 0
    for (i < 16384) {
      var slot int32 = i % 29
      var word int32 = (i / 29 * 37 + dictionary * 13) % 96
      var ch int32 = ((i * 893 + (i / 7) * 71) / 13) % 16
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

func main() {}
