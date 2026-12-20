// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Advances a two-material heat exchanger with a conservative stencil, inlet conditions and buffered time steps.
///|
pub fn benchmark() -> Int {
  let temperatures : FixedArray[Int] = FixedArray::make(2304, 0)
  let next_temperature : FixedArray[Int] = FixedArray::make(2304, 0)
  let conductivity : FixedArray[Int] = FixedArray::make(2304, 0)
  let mut digest = 17
  let mut experiment = 0
  while (experiment < 18) {
    let mut cell = 0
    while (cell < 2304) {
      let x = cell % 48
      let y = cell / 48
      temperatures[cell] = 1150 + (x * 19 + y * 31 + experiment * 37) % 630
      conductivity[cell] = 1 + ((x / 7) * (y / 5) + experiment) % 4
      cell = cell + 1
    }
    let mut tick = 0
    while (tick < 32) {
      cell = 0
      while (cell < 2304) {
        let x = cell % 48
        let y = cell / 48
        let here = temperatures[cell]
        let mut update = 0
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
        next_temperature[cell] = here + update / 40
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
