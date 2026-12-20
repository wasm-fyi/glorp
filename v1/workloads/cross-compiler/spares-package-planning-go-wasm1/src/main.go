package main

var optimal [769]int32
var pending_cost [769]int32
var picks [3845]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Finds minimum shipping cost across spare-part package types with stock limits and demand bands.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var center int32 = 0
  for (center < 28) {
    var demand int32 = 0
    for (demand <= 768) {
      optimal[demand] = 999999
      demand = demand + 1
    }
    optimal[0] = 0
    var pack_kind int32 = 0
    for (pack_kind < 5) {
      var units int32 = 11 + (pack_kind * 23 + center * 7) % 43
      var postage int32 = units * (4 + pack_kind) + (center * 31 + pack_kind * 19) % 53
      var stock int32 = 6 + (center * 17 + pack_kind * 23) % 12
      demand = 0
      for (demand <= 768) {
        var count int32 = 0
        var balance int32 = demand
        var best int32 = 999999
        var best_count int32 = 0
        for (balance >= 0 && count <= stock) {
          var proposed int32 = optimal[balance] + count * postage
          if (proposed < best) {
            best = proposed
            best_count = count
          }
          balance = balance - units
          count = count + 1
        }
        pending_cost[demand] = best
        picks[pack_kind * 769 + demand] = best_count
        demand = demand + 1
      }
      demand = 0
      for (demand <= 768) {
        optimal[demand] = pending_cost[demand]
        demand = demand + 1
      }
      pack_kind = pack_kind + 1
    }
    var index int32 = 0
    for (index < 80) {
      demand = 60 + (index * 17 + center * 13) % 654
      var candidate int32 = demand
      var chosen int32 = demand
      var min_cost int32 = 999999
      for (candidate <= demand + 24) {
        var fee int32 = optimal[candidate] + 13 * (candidate - demand)
        if (fee < min_cost) {
          min_cost = fee
          chosen = candidate
        }
        candidate = candidate + 1
      }
      digest = mix(digest, min_cost)
      digest = mix(digest, chosen)
      if (min_cost < 999999) {
        pack_kind = 5
        for (pack_kind > 0) {
          pack_kind = pack_kind - 1
          var count int32 = picks[pack_kind * 769 + chosen]
          digest = mix(digest, count)
          var units int32 = 11 + (pack_kind * 23 + center * 7) % 43
          chosen = chosen - count * units
        }
      }
      index = index + 1
    }
    center = center + 1
  }
  return digest
}

func main() {}
