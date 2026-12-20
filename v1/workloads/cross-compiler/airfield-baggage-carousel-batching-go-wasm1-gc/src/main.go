package main

var bags [85]int32
var exchanges [85]int32
var failures [85]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Assigns transit baggage to neighboring carousels using bounded lot capacity and inter-terminal exchange.
//go:wasmexport benchmark
func benchmark() int32 {
  var digest int32 = 17
  var schedule int32 = 0
  for (schedule < 31) {
    var line_id int32 = 0
    for (line_id < 85) {
      bags[line_id] = 0
      exchanges[line_id] = 0
      failures[line_id] = 0
      line_id = line_id + 1
    }
    var flight int32 = 0
    for (flight < 1910) {
      line_id = (17 * flight + 5 * (flight / 13) + schedule * 11) % 85
      var candidate int32 = (line_id + 23) % 85
      var load_size int32 = 7 + (flight * 31 + schedule * 13) % 147
      if (bags[line_id] + load_size > 161 && bags[candidate] + load_size <= 161) {
        exchanges[line_id] = exchanges[line_id] + load_size
        line_id = candidate
      }
      if (bags[line_id] + load_size > 161) {
        failures[line_id] = failures[line_id] + load_size
      } else {
        bags[line_id] = bags[line_id] + load_size
      }
      if (flight % 3 == 2) {
        var exit_line int32 = (31 * flight + schedule) % 85
        bags[exit_line] = bags[exit_line] / 3
      }
      flight = flight + 1
    }
    line_id = 0
    for (line_id < 85) {
      digest = mix(digest, bags[line_id] + 3 * exchanges[line_id] + 11 * failures[line_id])
      line_id = line_id + 1
    }
    schedule = schedule + 1
  }
  return digest
}

func main() {}
