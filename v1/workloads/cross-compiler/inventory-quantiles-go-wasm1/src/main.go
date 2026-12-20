package main

var bin_counts [1025]int32
var inventory [3072]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Uses a Fenwick histogram to track stock price percentiles during alternating batched restocks and markdowns.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var region int32 = 0
  for (region < 14) {
    var pos int32 = 0
    for (pos < 1025) {
      bin_counts[pos] = 0
      pos = pos + 1
    }
    var item int32 = 0
    for (item < 3072) {
      var price int32 = 1 + (item * 23 + (item / 11) * 69 + region * 7) % 1024
      inventory[item] = price
      pos = price
      for (pos <= 1024) {
        bin_counts[pos] = bin_counts[pos] + 1
        var step int32 = 1
        for ((pos / step) % 2 == 0) {
          step = step * 2
        }
        pos = pos + step
      }
      item = item + 1
    }
    var order int32 = 0
    for (order < 3072) {
      item = (order * 19 + region * 7) % 3072
      var old_price int32 = inventory[item]
      var new_price int32 = 1 + (old_price * 5 + (order % 17) * 39 + region) % 1024
      inventory[item] = new_price
      pos = old_price
      for (pos <= 1024) {
        bin_counts[pos] = bin_counts[pos] - 1
        var step int32 = 1
        for ((pos / step) % 2 == 0) {
          step = step * 2
        }
        pos = pos + step
      }
      pos = new_price
      for (pos <= 1024) {
        bin_counts[pos] = bin_counts[pos] + 1
        var step int32 = 1
        for ((pos / step) % 2 == 0) {
          step = step * 2
        }
        pos = pos + step
      }
      if (order % 13 == 0) {
        var target int32 = 1 + (order * 179 + region * 7) % 3072
        var jump int32 = 1024
        pos = 0
        for (jump > 0) {
          var candidate int32 = pos + jump
          if (candidate <= 1024) {
            if (bin_counts[candidate] < target) {
              target = target - bin_counts[candidate]
              pos = candidate
            }
          }
          jump = jump / 2
        }
        digest = mix(digest, pos + 1)
      }
      order = order + 1
    }
    region = region + 1
  }
  return digest
}

func main() {}
