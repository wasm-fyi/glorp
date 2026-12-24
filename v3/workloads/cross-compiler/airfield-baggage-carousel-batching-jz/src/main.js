function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Assigns transit baggage to neighboring carousels using bounded lot capacity and inter-terminal exchange.
const bags = new Int32Array(new ArrayBuffer(4 * 85), 0, 85)
const exchanges = new Int32Array(new ArrayBuffer(4 * 85), 0, 85)
const failures = new Int32Array(new ArrayBuffer(4 * 85), 0, 85)

function __workloadChecksum() {
  let digest = 17
  let schedule = 0
  while (schedule < 31) {
    let line_id = 0
    while (line_id < 85) {
      bags[line_id] = 0
      exchanges[line_id] = 0
      failures[line_id] = 0
      line_id = line_id + 1
    }
    let flight = 0
    while (flight < 1910) {
      line_id = (17 * flight + 5 * quot(flight, 13) + schedule * 11) % 85
      let candidate = (line_id + 23) % 85
      let load_size = 7 + (flight * 31 + schedule * 13) % 147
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
        let exit_line = (31 * flight + schedule) % 85
        bags[exit_line] = quot(bags[exit_line], 3)
      }
      flight = flight + 1
    }
    line_id = 0
    while (line_id < 85) {
      digest = mix(digest, bags[line_id] + 3 * exchanges[line_id] + 11 * failures[line_id])
      line_id = line_id + 1
    }
    schedule = schedule + 1
  }
  return digest
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
