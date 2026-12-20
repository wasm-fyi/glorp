package main

cooling: [32]i32
evaporator: [32]i32
defrost: [32]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Models refrigeration hysteresis and staggered defrost schedules for a series of rink compressor circuits.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  week: i32 = 0
  for (week < 46) {
    cooling = {}
    defrost = {}
    circuit: i32 = 0
    circuit = 0
    for (circuit < 32) {
      evaporator[circuit] = 190 + (17 * circuit + week * 11) % 79
      circuit = circuit + 1
    }
    clock: i32 = 0
    for (clock < 1320) {
      draw: i32 = 0
      circuit = 0
      for (circuit < 32) {
        ambient: i32 = 1 + (9 * (clock / 11) + week * 7 + circuit) % 7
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
