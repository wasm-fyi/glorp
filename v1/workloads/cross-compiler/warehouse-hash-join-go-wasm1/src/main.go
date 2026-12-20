package main

var heads [1024]int32
var links [3072]int32
var sku [3072]int32
var price [3072]int32
var totals [96]int32
var counts [96]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Build-side chaining and grouped fact/dimension aggregation with duplicate keys.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var week int32 = 0
  for (week < 18) {
    var i int32 = 0
    for (i < 1024) {
      heads[i] = -1
      i = i + 1
    }
    i = 0
    for (i < 96) {
      totals[i] = 0
      counts[i] = 0
      i = i + 1
    }
    i = 0
    for (i < 3072) {
      var key int32 = (i * 853 + (i / 9) * 149 + week * 67) % 2707
      var slot int32 = (key * 677) % 1024
      sku[i] = key
      price[i] = (i * 557 + week * 17) % 1909 + 1
      links[i] = heads[slot]
      heads[slot] = i
      i = i + 1
    }
    i = 0
    for (i < 8192) {
      var key int32 = (i * 619 + (i / 21) * 411 + week * 107) % 3019
      var quantity int32 = ((i * 17) % 23) + 1
      var record int32 = heads[(key * 677) % 1024]
      var region int32 = (i / 63) % 12
      for (record >= 0) {
        if (sku[record] == key) {
          var group int32 = region * 8 + (record * 11 + week) % 8
          totals[group] = totals[group] + price[record] * quantity
          counts[group] = counts[group] + 1
        }
        record = links[record]
      }
      i = i + 1
    }
    i = 0
    for (i < 96) {
      digest = mix(digest, totals[i])
      digest = mix(digest, counts[i])
      i = i + 1
    }
    week = week + 1
  }
  return digest
}

func main() {}
