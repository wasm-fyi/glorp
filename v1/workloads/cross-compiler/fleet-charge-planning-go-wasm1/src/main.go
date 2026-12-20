package main

var energy [192]int32
var price [193]int32
var cheaper [193]int32
var station_stack [193]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Plans minimum-cost fleet charging with next-cheaper station indexes and a hard battery capacity.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var route int32 = 0
  for (route < 32) {
    var i int32 = 0
    var capacity int32 = 30 + route % 11
    for (i < 192) {
      energy[i] = 2 + (i * 17 + route * 11 + (i / 9) * 23) % 13
      price[i] = 3 + (i * 31 + route * 23 + (i / 11) * 17) % 113
      i = i + 1
    }
    price[192] = 0
    station_stack[0] = 192
    var used int32 = 1
    i = 192
    for (i > 0) {
      i = i - 1
      var dropping int32 = 1
      for (used > 0 && dropping > 0) {
        var ahead int32 = station_stack[used - 1]
        if (price[ahead] >= price[i]) {
          used = used - 1
        } else {
          dropping = 0
        }
      }
      cheaper[i] = station_stack[used - 1]
      station_stack[used] = i
      used = used + 1
    }
    var stored int32 = 0
    var expense int32 = 0
    i = 0
    for (i < 192) {
      var desired int32 = 0
      var j int32 = i
      for (j < cheaper[i] && desired < capacity) {
        desired = desired + energy[j]
        j = j + 1
      }
      if (desired > capacity) {
        desired = capacity
      }
      if (desired > stored) {
        expense = expense + (desired - stored) * price[i]
        stored = desired
      }
      stored = stored - energy[i]
      i = i + 1
    }
    digest = mix(digest, expense)
    route = route + 1
  }
  return digest
}

func main() {}
