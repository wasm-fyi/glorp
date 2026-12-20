package main

var supply [192]int32
var return_water [192]int32
var demand [192]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Solves hot water delivery and return temperatures across a district ring with weather driven withdrawal.
//go:wasmexport benchmark
func benchmark() int32 {
  var digest int32 = 17
  var weather int32 = 0
  for (weather < 30) {
    clear(supply[:])
    clear(return_water[:])
    var node int32 = 0
    node = 0
    for (node < 192) {
      supply[node] = 520 + (13 * node + 31 * weather) % 270
      demand[node] = 8 + (11 * node + 5 * (weather / 3)) % 83
      node = node + 1
    }
    var sweep int32 = 0
    for (sweep < 22) {
      node = 0
      for (node < 192) {
        var inlet int32 = supply[(node + 191) % 192]
        var outlet int32 = (3 * supply[node] + inlet + 4 * (780 - demand[node])) / 8
        return_water[node] = (3 * outlet + return_water[(node + 1) % 192]) / 4
        supply[node] = outlet
        node = node + 1
      }
      sweep = sweep + 1
    }
    node = 0
    for (node < 192) {
      digest = mix(digest, supply[node] - return_water[node] + 900)
      node = node + 1
    }
    weather = weather + 1
  }
  return digest
}

func main() {}
