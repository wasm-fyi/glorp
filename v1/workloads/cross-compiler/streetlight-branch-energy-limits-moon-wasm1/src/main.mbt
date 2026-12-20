// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Runs neighborhood streetlight dimming with feeder caps, illumination constraints and temporally smoothed readings.
///|
pub fn benchmark() -> Int {
  let electrical_load : FixedArray[Int] = FixedArray::make(128, 0)
  let illumination : FixedArray[Int] = FixedArray::make(128, 0)
  let dimming : FixedArray[Int] = FixedArray::make(128, 0)
  let mut digest = 17
  let mut city = 0
  while (city < 26) {
    let mut lamp = 0
    while (lamp < 128) {
      electrical_load[lamp] = 0
      dimming[lamp] = 0
      lamp = lamp + 1
    }
    let mut step_id = 0
    while (step_id < 217) {
      lamp = 0
      while (lamp < 128) {
        illumination[lamp] = 36 + (31 * lamp + 13 * step_id + 79 * city) % 144
        lamp = lamp + 1
      }
      let mut feeder = 0
      while (feeder < 16) {
        let mut consumed = 0
        let mut idx = 0
        while (idx < 8) {
          lamp = 8 * feeder + idx
          let need = (illumination[lamp] + illumination[(lamp + 127) % 128]) / 2
          if (need < 100 && dimming[lamp] < 7 && consumed < 182) {
            dimming[lamp] = dimming[lamp] + 1
          } else if ((need > 110 || consumed > 194) && dimming[lamp] > 0) {
            dimming[lamp] = dimming[lamp] - 1
          }
          let power = 3 + 5 * dimming[lamp]
          electrical_load[lamp] = (electrical_load[lamp] * 7 + power * 16) / 8
          consumed = consumed + power
          idx = idx + 1
        }
        feeder = feeder + 1
      }
      step_id = step_id + 1
    }
    lamp = 0
    while (lamp < 128) {
      digest = mix(digest, electrical_load[lamp] * 9 + dimming[lamp])
      lamp = lamp + 1
    }
    city = city + 1
  }
  return digest
}
