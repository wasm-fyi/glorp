package main

var input [4096]int32
var output [4096]int32
var tokens [8192]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Greedy LZSS over a 256-byte window with 4..31 byte overlapping matches.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var batch int32 = 0
  for (batch < 10) {
    var i int32 = 0
    for (i < 4096) {
      var channel int32 = (i / 19) % 6
      input[i] = ((i % 19) * 59 + channel * 41 + batch) % 251
      if (i % 277 < 11) {
        input[i] = (i * 199 + batch * 143) % 251
      }
      i = i + 1
    }
    i = 0
    var used int32 = 0
    for (i < 4096) {
      var best int32 = 3
      var offset int32 = 0
      var distance int32 = 1
      for (distance <= 256 && distance <= i) {
        if (input[i - distance] == input[i]) {
          var length int32 = 1
          for (length < 31 && i + length < 4096 && input[i + length - distance] == input[i + length]) {
            length = length + 1
          }
          if (length > best) {
            best = length
            offset = distance
          }
        }
        distance = distance + 1
      }
      if (offset == 0) {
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
    var pos int32 = 0
    i = 0
    for (i < used) {
      var token int32 = tokens[i]
      digest = mix(digest, token)
      i = i + 1
      if (token < 256) {
        output[pos] = token
        pos = pos + 1
      } else {
        var distance int32 = tokens[i]
        digest = mix(digest, distance)
        i = i + 1
        var left int32 = token - 256
        for (left > 0) {
          output[pos] = output[pos - distance]
          pos = pos + 1
          left = left - 1
        }
      }
    }
    if (pos != 4096) {
      return -1
    }
    i = 0
    for (i < pos) {
      if (output[i] != input[i]) {
        return -1
      }
      digest = mix(digest, output[i])
      i = i + 1
    }
    batch = batch + 1
  }
  return digest
}

func main() {}
