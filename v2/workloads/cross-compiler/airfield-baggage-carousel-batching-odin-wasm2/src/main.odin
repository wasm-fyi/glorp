package main

bags: [85]i32
exchanges: [85]i32
failures: [85]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Assigns transit baggage to neighboring carousels using bounded lot capacity and inter-terminal exchange.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  schedule: i32 = 0
  for (schedule < 31) {
    bags = {}
    exchanges = {}
    failures = {}
    line_id: i32 = 0
    flight: i32 = 0
    for (flight < 1910) {
      line_id = (17 * flight + 5 * (flight / 13) + schedule * 11) % 85
      candidate: i32 = (line_id + 23) % 85
      load_size: i32 = 7 + (flight * 31 + schedule * 13) % 147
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
        exit_line: i32 = (31 * flight + schedule) % 85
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
