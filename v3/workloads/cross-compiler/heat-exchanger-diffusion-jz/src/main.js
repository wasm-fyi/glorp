function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Advances a two-material heat exchanger with a conservative stencil, inlet conditions and buffered time steps.
const temperatures = new Int32Array(new ArrayBuffer(4 * 2304), 0, 2304)
const next_temperature = new Int32Array(new ArrayBuffer(4 * 2304), 0, 2304)
const conductivity = new Int32Array(new ArrayBuffer(4 * 2304), 0, 2304)

function __workloadChecksum() {
  let digest = 17
  let experiment = 0
  while (experiment < 18) {
    let cell = 0
    while (cell < 2304) {
      let x = cell % 48
      let y = quot(cell, 48)
      temperatures[cell] = 1150 + (x * 19 + y * 31 + experiment * 37) % 630
      conductivity[cell] = 1 + (quot(x, 7) * quot(y, 5) + experiment) % 4
      cell = cell + 1
    }
    let tick = 0
    while (tick < 32) {
      cell = 0
      while (cell < 2304) {
        let x = cell % 48
        let y = quot(cell, 48)
        let here = temperatures[cell]
        let update = 0
        if (x > 0) {
          let conduct = conductivity[cell] + conductivity[cell - 1]
          update = update + conduct * (temperatures[cell - 1] - here)
        } else {
          update = update + 3 * (500 - here)
        }
        if (x < 47) {
          let conduct = conductivity[cell] + conductivity[cell + 1]
          update = update + conduct * (temperatures[cell + 1] - here)
        } else {
          update = update + 3 * (800 - here)
        }
        if (y > 0) {
          let conduct = conductivity[cell] + conductivity[cell - 48]
          update = update + conduct * (temperatures[cell - 48] - here)
        } else {
          update = update + 2 * (3200 + (tick * experiment + x * 31) % 440 - here)
        }
        if (y < 47) {
          let conduct = conductivity[cell] + conductivity[cell + 48]
          update = update + conduct * (temperatures[cell + 48] - here)
        } else {
          update = update + 2 * (2940 + (x * experiment + tick * 17) % 390 - here)
        }
        next_temperature[cell] = here + quot(update, 40)
        cell = cell + 1
      }
      cell = 0
      while (cell < 2304) {
        temperatures[cell] = next_temperature[cell]
        cell = cell + 1
      }
      tick = tick + 1
    }
    cell = 0
    while (cell < 2304) {
      digest = mix(digest, temperatures[cell])
      cell = cell + 1
    }
    experiment = experiment + 1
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
