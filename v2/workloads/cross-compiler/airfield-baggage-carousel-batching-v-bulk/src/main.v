module main

__global (
    bags []int
    exchanges []int
    failures []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Assigns transit baggage to neighboring carousels using bounded lot capacity and inter-terminal exchange.
@[export: 'benchmark']
fn benchmark() int {
    if bags.len == 0 {
        bags = []int{len: 85, init: 0}
    }
    if exchanges.len == 0 {
        exchanges = []int{len: 85, init: 0}
    }
    if failures.len == 0 {
        failures = []int{len: 85, init: 0}
    }
  mut digest := 17
  mut schedule := 0
  for schedule < 31 {
    mut line_id := 0
    for line_id < 85 {
      bags[line_id] = 0
      exchanges[line_id] = 0
      failures[line_id] = 0
      line_id = line_id + 1
    }
    mut flight := 0
    for flight < 1910 {
      line_id = (17 * flight + 5 * (flight / 13) + schedule * 11) % 85
      mut candidate := (line_id + 23) % 85
      mut load_size := 7 + (flight * 31 + schedule * 13) % 147
      if bags[line_id] + load_size > 161 && bags[candidate] + load_size <= 161 {
        exchanges[line_id] = exchanges[line_id] + load_size
        line_id = candidate
      }
      if bags[line_id] + load_size > 161 {
        failures[line_id] = failures[line_id] + load_size
      } else {
        bags[line_id] = bags[line_id] + load_size
      }
      if flight % 3 == 2 {
        mut exit_line := (31 * flight + schedule) % 85
        bags[exit_line] = bags[exit_line] / 3
      }
      flight = flight + 1
    }
    line_id = 0
    for line_id < 85 {
      digest = mix(digest, bags[line_id] + 3 * exchanges[line_id] + 11 * failures[line_id])
      line_id = line_id + 1
    }
    schedule = schedule + 1
  }
  return digest
}
