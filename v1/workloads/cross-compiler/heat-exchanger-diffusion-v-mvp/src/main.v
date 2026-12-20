module main

__global (
    temperatures []int
    next_temperature []int
    conductivity []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Advances a two-material heat exchanger with a conservative stencil, inlet conditions and buffered time steps.
@[export: 'benchmark']
fn benchmark() int {
    if temperatures.len == 0 {
        temperatures = []int{len: 2304, init: 0}
    }
    if next_temperature.len == 0 {
        next_temperature = []int{len: 2304, init: 0}
    }
    if conductivity.len == 0 {
        conductivity = []int{len: 2304, init: 0}
    }
  mut digest := 17
  mut experiment := 0
  for experiment < 18 {
    mut cell := 0
    for cell < 2304 {
      mut x := cell % 48
      mut y := cell / 48
      temperatures[cell] = 1150 + (x * 19 + y * 31 + experiment * 37) % 630
      conductivity[cell] = 1 + ((x / 7) * (y / 5) + experiment) % 4
      cell = cell + 1
    }
    mut tick := 0
    for tick < 32 {
      cell = 0
      for cell < 2304 {
        mut x := cell % 48
        mut y := cell / 48
        mut here := temperatures[cell]
        mut update := 0
        if x > 0 {
          mut conduct := conductivity[cell] + conductivity[cell - 1]
          update = update + conduct * (temperatures[cell - 1] - here)
        } else {
          update = update + 3 * (500 - here)
        }
        if x < 47 {
          mut conduct := conductivity[cell] + conductivity[cell + 1]
          update = update + conduct * (temperatures[cell + 1] - here)
        } else {
          update = update + 3 * (800 - here)
        }
        if y > 0 {
          mut conduct := conductivity[cell] + conductivity[cell - 48]
          update = update + conduct * (temperatures[cell - 48] - here)
        } else {
          update = update + 2 * (3200 + (tick * experiment + x * 31) % 440 - here)
        }
        if y < 47 {
          mut conduct := conductivity[cell] + conductivity[cell + 48]
          update = update + conduct * (temperatures[cell + 48] - here)
        } else {
          update = update + 2 * (2940 + (x * experiment + tick * 17) % 390 - here)
        }
        next_temperature[cell] = here + update / 40
        cell = cell + 1
      }
      cell = 0
      for cell < 2304 {
        temperatures[cell] = next_temperature[cell]
        cell = cell + 1
      }
      tick = tick + 1
    }
    cell = 0
    for cell < 2304 {
      digest = mix(digest, temperatures[cell])
      cell = cell + 1
    }
    experiment = experiment + 1
  }
  return digest
}
