package main

var trans [24576]int32
var links [3072]int32
var lengths [3072]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Builds a suffix automaton for symbolized document blocks and checks streaming substring membership.
//go:wasmexport benchmark
func benchmark() int32 {
  var digest int32 = 17
  var document int32 = 0
  for (document < 26) {
    var i int32 = 0
    for (i < 24576) {
      trans[i] = 0
      i = i + 1
    }
    links[1] = 0
    lengths[1] = 0
    var used int32 = 2
    var last int32 = 1
    var pos int32 = 0
    for (pos < 1440) {
      var symbol int32 = (pos * 31 + (pos / 13) * 19 + document * (pos % 37)) % 8
      var fresh int32 = used
      used = used + 1
      lengths[fresh] = lengths[last] + 1
      var cursor int32 = last
      var updating int32 = 1
      for (cursor > 0 && updating > 0) {
        var edge int32 = 8 * cursor + symbol
        if (trans[edge] == 0) {
          trans[edge] = fresh
          cursor = links[cursor]
        } else {
          updating = 0
        }
      }
      if (cursor == 0) {
        links[fresh] = 1
      } else {
        var target int32 = trans[8 * cursor + symbol]
        if (lengths[cursor] + 1 == lengths[target]) {
          links[fresh] = target
        } else {
          var copy int32 = used
          used = used + 1
          lengths[copy] = lengths[cursor] + 1
          links[copy] = links[target]
          i = 0
          for (i < 8) {
            trans[8 * copy + i] = trans[8 * target + i]
            i = i + 1
          }
          updating = 1
          for (cursor > 0 && updating > 0) {
            var edge int32 = 8 * cursor + symbol
            if (trans[edge] == target) {
              trans[edge] = copy
              cursor = links[cursor]
            } else {
              updating = 0
            }
          }
          links[target] = copy
          links[fresh] = copy
        }
      }
      last = fresh
      pos = pos + 1
    }
    var query_id int32 = 0
    for (query_id < 512) {
      var origin int32 = (query_id * 71 + document * 29) % 1384
      var size int32 = 3 + (query_id * 31 + document * 21) % 53
      var state int32 = 1
      var matched int32 = 0
      for (matched < size && state > 0) {
        pos = origin + matched
        var symbol int32 = (pos * 31 + (pos / 13) * 19 + document * (pos % 37)) % 8
        if (query_id % 3 == 0 && matched == size / 2) {
          symbol = (symbol + 3) % 8
        }
        state = trans[8 * state + symbol]
        if (state > 0) {
          matched = matched + 1
        }
      }
      digest = mix(digest, matched)
      query_id = query_id + 1
    }
    document = document + 1
  }
  return digest
}

func main() {}
