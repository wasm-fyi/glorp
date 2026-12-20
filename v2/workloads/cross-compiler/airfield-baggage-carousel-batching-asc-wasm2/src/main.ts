// Fold benchmark outputs in the same order as the independent model.
function mix(digest: i32, value: i32): i32 {
  return (digest * 31 + value) % 16777213;
}

// Assigns transit baggage to neighboring carousels using bounded lot capacity and inter-terminal exchange.
const bags = new StaticArray<i32>(85);
const exchanges = new StaticArray<i32>(85);
const failures = new StaticArray<i32>(85);
export function benchmark(): i32 {
  let digest = 17;
  let schedule = 0;
  while (schedule < 31) {
    memory.fill(changetype<usize>(bags), 0, 85 * sizeof<i32>());
    memory.fill(changetype<usize>(exchanges), 0, 85 * sizeof<i32>());
    memory.fill(changetype<usize>(failures), 0, 85 * sizeof<i32>());
    let line_id = 0;
    let flight = 0;
    while (flight < 1910) {
      line_id = (17 * flight + 5 * (flight / 13) + schedule * 11) % 85;
      let candidate = (line_id + 23) % 85;
      let load_size = 7 + (flight * 31 + schedule * 13) % 147;
      if (bags[line_id] + load_size > 161 && bags[candidate] + load_size <= 161) {
        exchanges[line_id] = exchanges[line_id] + load_size;
        line_id = candidate;
      }
      if (bags[line_id] + load_size > 161) {
        failures[line_id] = failures[line_id] + load_size;
      } else {
        bags[line_id] = bags[line_id] + load_size;
      }
      if (flight % 3 == 2) {
        let exit_line = (31 * flight + schedule) % 85;
        bags[exit_line] = bags[exit_line] / 3;
      }
      flight = flight + 1;
    }
    line_id = 0;
    while (line_id < 85) {
      digest = mix(digest, bags[line_id] + 3 * exchanges[line_id] + 11 * failures[line_id]);
      line_id = line_id + 1;
    }
    schedule = schedule + 1;
  }
  return digest;
}
