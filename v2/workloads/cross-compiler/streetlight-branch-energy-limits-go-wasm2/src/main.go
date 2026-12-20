package main

var electrical_load [128]int32
var illumination [128]int32
var dimming [128]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Runs neighborhood streetlight dimming with feeder caps, illumination constraints and temporally smoothed readings.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var city int32 = 0
  for (city < 26) {
    clear(electrical_load[:])
    clear(dimming[:])
    var lamp int32 = 0
    var step_id int32 = 0
    for (step_id < 217) {
      lamp = 0
      for (lamp < 128) {
        illumination[lamp] = 36 + (31 * lamp + 13 * step_id + 79 * city) % 144
        lamp = lamp + 1
      }
      var feeder int32 = 0
      for (feeder < 16) {
        var consumed int32 = 0
        var idx int32 = 0
        for (idx < 8) {
          lamp = 8 * feeder + idx
          var need int32 = (illumination[lamp] + illumination[(lamp + 127) % 128]) / 2
          if (need < 100 && dimming[lamp] < 7 && consumed < 182) {
            dimming[lamp] = dimming[lamp] + 1
          } else if ((need > 110 || consumed > 194) && dimming[lamp] > 0) {
            dimming[lamp] = dimming[lamp] - 1
          }
          var power int32 = 3 + 5 * dimming[lamp]
          electrical_load[lamp] = (electrical_load[lamp] * 7 + power * 16) / 8
          consumed = consumed + power
          idx = idx + 1
        }
        feeder = feeder + 1
      }
      step_id = step_id + 1
    }
    lamp = 0
    for (lamp < 128) {
      digest = mix(digest, electrical_load[lamp] * 9 + dimming[lamp])
      lamp = lamp + 1
    }
    city = city + 1
  }
  return digest
}

func main() {}
