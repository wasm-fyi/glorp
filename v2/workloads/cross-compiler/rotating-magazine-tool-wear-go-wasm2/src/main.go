package main

var wear [72]int32
var installed [72]int32
var renewals [12]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Dispatches milling jobs across a rotating tool magazine and accounts for wear dependent tool retirement.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var batch int32 = 0
  for (batch < 34) {
    clear(wear[:])
    clear(installed[:])
    var tool int32 = 0
    var band int32 = 0
    for (band < 12) {
      renewals[band] = 0
      band = band + 1
    }
    var operation int32 = 0
    var cursor int32 = batch % 72
    var service_time int32 = 0
    for (operation < 2550) {
      band = (29 * operation + 7 * (operation / 11) + 5 * batch) % 12
      var depth int32 = 2 + (31 * operation + 3 * batch) % 35
      var distance int32 = 0
      var found int32 = 0
      for (distance < 72 && found == 0) {
        tool = (cursor + distance) % 72
        if (tool % 12 == band) {
          if (wear[tool] + depth < 210) {
            wear[tool] = wear[tool] + depth
            installed[tool] = installed[tool] + 1
            cursor = tool
            service_time = service_time + distance + depth
            found = 1
          } else {
            wear[tool] = 0
            renewals[band] = renewals[band] + 1
            service_time = service_time + 23 + distance
          }
        }
        distance = distance + 1
      }
      operation = operation + 1
    }
    band = 0
    for (band < 12) {
      digest = mix(digest, renewals[band])
      band = band + 1
    }
    tool = 0
    for (tool < 72) {
      digest = mix(digest, installed[tool] + wear[tool])
      tool = tool + 1
    }
    digest = mix(digest, service_time)
    batch = batch + 1
  }
  return digest
}

func main() {}
