package main

var temperatures [2304]int32
var next_temperature [2304]int32
var conductivity [2304]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Advances a two-material heat exchanger with a conservative stencil, inlet conditions and buffered time steps.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var experiment int32 = 0
  for (experiment < 18) {
    var cell int32 = 0
    for (cell < 2304) {
      var x int32 = cell % 48
      var y int32 = cell / 48
      temperatures[cell] = 1150 + (x * 19 + y * 31 + experiment * 37) % 630
      conductivity[cell] = 1 + ((x / 7) * (y / 5) + experiment) % 4
      cell = cell + 1
    }
    var tick int32 = 0
    for (tick < 32) {
      cell = 0
      for (cell < 2304) {
        var x int32 = cell % 48
        var y int32 = cell / 48
        var here int32 = temperatures[cell]
        var update int32 = 0
        if (x > 0) {
          var conduct int32 = conductivity[cell] + conductivity[cell - 1]
          update = update + conduct * (temperatures[cell - 1] - here)
        } else {
          update = update + 3 * (500 - here)
        }
        if (x < 47) {
          var conduct int32 = conductivity[cell] + conductivity[cell + 1]
          update = update + conduct * (temperatures[cell + 1] - here)
        } else {
          update = update + 3 * (800 - here)
        }
        if (y > 0) {
          var conduct int32 = conductivity[cell] + conductivity[cell - 48]
          update = update + conduct * (temperatures[cell - 48] - here)
        } else {
          update = update + 2 * (3200 + (tick * experiment + x * 31) % 440 - here)
        }
        if (y < 47) {
          var conduct int32 = conductivity[cell] + conductivity[cell + 48]
          update = update + conduct * (temperatures[cell + 48] - here)
        } else {
          update = update + 2 * (2940 + (x * experiment + tick * 17) % 390 - here)
        }
        next_temperature[cell] = here + update / 40
        cell = cell + 1
      }
      cell = 0
      for (cell < 2304) {
        temperatures[cell] = next_temperature[cell]
        cell = cell + 1
      }
      tick = tick + 1
    }
    cell = 0
    for (cell < 2304) {
      digest = mix(digest, temperatures[cell])
      cell = cell + 1
    }
    experiment = experiment + 1
  }
  return digest
}

func main() {}
