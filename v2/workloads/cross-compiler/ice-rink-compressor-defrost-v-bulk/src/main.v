module main

__global (
    cooling []int
    evaporator []int
    defrost []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Models refrigeration hysteresis and staggered defrost schedules for a series of rink compressor circuits.
@[export: 'benchmark']
fn benchmark() int {
    if cooling.len == 0 {
        cooling = []int{len: 32, init: 0}
    }
    if evaporator.len == 0 {
        evaporator = []int{len: 32, init: 0}
    }
    if defrost.len == 0 {
        defrost = []int{len: 32, init: 0}
    }
  mut digest := 17
  mut week := 0
  for week < 46 {
    mut circuit := 0
    for circuit < 32 {
      cooling[circuit] = 0
      defrost[circuit] = 0
      circuit = circuit + 1
    }
    circuit = 0
    for circuit < 32 {
      evaporator[circuit] = 190 + (17 * circuit + week * 11) % 79
      circuit = circuit + 1
    }
    mut clock := 0
    for clock < 1320 {
      mut draw := 0
      circuit = 0
      for circuit < 32 {
        mut ambient := 1 + (9 * (clock / 11) + week * 7 + circuit) % 7
        if (clock + 23 * circuit) % 137 == 0 {
          defrost[circuit] = 4 + circuit % 7
        }
        if defrost[circuit] > 0 {
          cooling[circuit] = 0
          defrost[circuit] = defrost[circuit] - 1
        } else if evaporator[circuit] > 211 + circuit % 11 {
          cooling[circuit] = 1
        } else if evaporator[circuit] < 174 + circuit % 7 {
          cooling[circuit] = 0
        }
        evaporator[circuit] = evaporator[circuit] + ambient - cooling[circuit] * (5 + circuit % 6)
        draw = draw + cooling[circuit] * (83 + circuit) + defrost[circuit] * 9
        circuit = circuit + 1
      }
      if clock % 13 == 12 {
        digest = mix(digest, draw)
      }
      clock = clock + 1
    }
    week = week + 1
  }
  return digest
}
