// Fold benchmark outputs in the same order as the independent model.
function mix(digest: i32, value: i32): i32 {
  return (digest * 31 + value) % 16777213;
}

// Models refrigeration hysteresis and staggered defrost schedules for a series of rink compressor circuits.
const cooling = new StaticArray<i32>(32);
const evaporator = new StaticArray<i32>(32);
const defrost = new StaticArray<i32>(32);
export function benchmark(): i32 {
  let digest = 17;
  let week = 0;
  while (week < 46) {
    memory.fill(changetype<usize>(cooling), 0, 32 * sizeof<i32>());
    memory.fill(changetype<usize>(defrost), 0, 32 * sizeof<i32>());
    let circuit = 0;
    circuit = 0;
    while (circuit < 32) {
      evaporator[circuit] = 190 + (17 * circuit + week * 11) % 79;
      circuit = circuit + 1;
    }
    let clock = 0;
    while (clock < 1320) {
      let draw = 0;
      circuit = 0;
      while (circuit < 32) {
        let ambient = 1 + (9 * (clock / 11) + week * 7 + circuit) % 7;
        if ((clock + 23 * circuit) % 137 == 0) {
          defrost[circuit] = 4 + circuit % 7;
        }
        if (defrost[circuit] > 0) {
          cooling[circuit] = 0;
          defrost[circuit] = defrost[circuit] - 1;
        } else if (evaporator[circuit] > 211 + circuit % 11) {
          cooling[circuit] = 1;
        } else if (evaporator[circuit] < 174 + circuit % 7) {
          cooling[circuit] = 0;
        }
        evaporator[circuit] = evaporator[circuit] + ambient - cooling[circuit] * (5 + circuit % 6);
        draw = draw + cooling[circuit] * (83 + circuit) + defrost[circuit] * 9;
        circuit = circuit + 1;
      }
      if (clock % 13 == 12) {
        digest = mix(digest, draw);
      }
      clock = clock + 1;
    }
    week = week + 1;
  }
  return digest;
}
