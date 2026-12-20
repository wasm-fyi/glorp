package main

temperatures: [2304]i32
next_temperature: [2304]i32
conductivity: [2304]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Advances a two-material heat exchanger with a conservative stencil, inlet conditions and buffered time steps.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  experiment: i32 = 0
  for (experiment < 18) {
    cell: i32 = 0
    for (cell < 2304) {
      x: i32 = cell % 48
      y: i32 = cell / 48
      temperatures[cell] = 1150 + (x * 19 + y * 31 + experiment * 37) % 630
      conductivity[cell] = 1 + ((x / 7) * (y / 5) + experiment) % 4
      cell = cell + 1
    }
    tick: i32 = 0
    for (tick < 32) {
      cell = 0
      for (cell < 2304) {
        x: i32 = cell % 48
        y: i32 = cell / 48
        here: i32 = temperatures[cell]
        update: i32 = 0
        if (x > 0) {
          conduct: i32 = conductivity[cell] + conductivity[cell - 1]
          update = update + conduct * (temperatures[cell - 1] - here)
        } else {
          update = update + 3 * (500 - here)
        }
        if (x < 47) {
          conduct: i32 = conductivity[cell] + conductivity[cell + 1]
          update = update + conduct * (temperatures[cell + 1] - here)
        } else {
          update = update + 3 * (800 - here)
        }
        if (y > 0) {
          conduct: i32 = conductivity[cell] + conductivity[cell - 48]
          update = update + conduct * (temperatures[cell - 48] - here)
        } else {
          update = update + 2 * (3200 + (tick * experiment + x * 31) % 440 - here)
        }
        if (y < 47) {
          conduct: i32 = conductivity[cell] + conductivity[cell + 48]
          update = update + conduct * (temperatures[cell + 48] - here)
        } else {
          update = update + 2 * (2940 + (x * experiment + tick * 17) % 390 - here)
        }
        next_temperature[cell] = here + update / 40
        cell = cell + 1
      }
      cell = 0
      for (cell < 2304) {
        temperatures[cell] = next_temperature[cell]
        cell = cell + 1
      }
      tick = tick + 1
    }
    cell = 0
    for (cell < 2304) {
      digest = mix(digest, temperatures[cell])
      cell = cell + 1
    }
    experiment = experiment + 1
  }
  return digest
}
