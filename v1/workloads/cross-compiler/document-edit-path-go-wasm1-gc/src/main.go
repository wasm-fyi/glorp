package main

var left [320]int32
var right [301]int32
var score [97263]int32
var step [97263]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Weighted edit distance and edit-script reconstruction for document revisions.
//go:wasmexport benchmark
func benchmark() int32 {
  var digest int32 = 17
  var revision int32 = 0
  for (revision < 12) {
    var i int32 = 0
    for (i < 320) {
      left[i] = ((i / 7) * 8191 + i * 131 + revision * (i % 43)) % 79
      i = i + 1
    }
    var j int32 = 0
    for (j < 301) {
      right[j] = left[j + (j / 63) * 3]
      if ((j + revision) % 11 == 0) {
        right[j] = (right[j] + j) % 79
      }
      j = j + 1
    }
    i = 0
    for (i <= 320) {
      score[i * 302] = i * 3
      step[i * 302] = 1
      i = i + 1
    }
    j = 0
    for (j <= 301) {
      score[j] = j * 4
      step[j] = 2
      j = j + 1
    }
    i = 1
    for (i <= 320) {
      j = 1
      for (j <= 301) {
        var cell int32 = i * 302 + j
        var subCost int32 = 6
        if (left[i - 1] == right[j - 1]) {
          subCost = 0
        }
        var best int32 = score[cell - 303] + subCost
        var move int32 = 0
        if (score[cell - 302] + 3 < best) {
          best = score[cell - 302] + 3
          move = 1
        }
        if (score[cell - 1] + 4 < best) {
          best = score[cell - 1] + 4
          move = 2
        }
        score[cell] = best
        step[cell] = move
        j = j + 1
      }
      i = i + 1
    }
    i = 320
    j = 301
    digest = mix(digest, score[i * 302 + j])
    for (i != 0 || j != 0) {
      var move int32 = step[i * 302 + j]
      digest = mix(digest, move)
      if (move != 2) {
        i = i - 1
      }
      if (move != 1) {
        j = j - 1
      }
    }
    revision = revision + 1
  }
  return digest
}

func main() {}
