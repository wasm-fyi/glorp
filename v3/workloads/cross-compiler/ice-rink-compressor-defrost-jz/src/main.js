function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Models refrigeration hysteresis and staggered defrost schedules for a series of rink compressor circuits.
const cooling = new Int32Array(new ArrayBuffer(4 * 32), 0, 32)
const evaporator = new Int32Array(new ArrayBuffer(4 * 32), 0, 32)
const defrost = new Int32Array(new ArrayBuffer(4 * 32), 0, 32)

function __workloadChecksum() {
  let digest = 17
  let week = 0
  while (week < 46) {
    let circuit = 0
    while (circuit < 32) {
      cooling[circuit] = 0
      defrost[circuit] = 0
      circuit = circuit + 1
    }
    circuit = 0
    while (circuit < 32) {
      evaporator[circuit] = 190 + (17 * circuit + week * 11) % 79
      circuit = circuit + 1
    }
    let clock = 0
    while (clock < 1320) {
      let draw = 0
      circuit = 0
      while (circuit < 32) {
        let ambient = 1 + (9 * quot(clock, 11) + week * 7 + circuit) % 7
        if ((clock + 23 * circuit) % 137 == 0) {
          defrost[circuit] = 4 + circuit % 7
        }
        if (defrost[circuit] > 0) {
          cooling[circuit] = 0
          defrost[circuit] = defrost[circuit] - 1
        } else if (evaporator[circuit] > 211 + circuit % 11) {
          cooling[circuit] = 1
        } else if (evaporator[circuit] < 174 + circuit % 7) {
          cooling[circuit] = 0
        }
        evaporator[circuit] = evaporator[circuit] + ambient - cooling[circuit] * (5 + circuit % 6)
        draw = draw + cooling[circuit] * (83 + circuit) + defrost[circuit] * 9
        circuit = circuit + 1
      }
      if (clock % 13 == 12) {
        digest = mix(digest, draw)
      }
      clock = clock + 1
    }
    week = week + 1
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
