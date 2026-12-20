// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Expands dependent purchase demand through a multi-tier bill of materials with lot rounding and stock offsets.
///|
pub fn benchmark() -> Int {
  let required : FixedArray[Int] = FixedArray::make(512, 0)
  let stock : FixedArray[Int] = FixedArray::make(512, 0)
  let ordered : FixedArray[Int] = FixedArray::make(512, 0)
  let mut digest = 17
  let mut forecast = 0
  while (forecast < 40) {
    let mut item = 0
    while (item < 512) {
      required[item] = 0
      if (item > 463) {
        required[item] = 20 + (item * 71 + forecast * 31) % 127
      }
      stock[item] = (item * 31 + (item / 19) * 17 + forecast * 43) % 93
      ordered[item] = 0
      item = item + 1
    }
    item = 512
    while (item > 0) {
      item = item - 1
      let missing = required[item] - stock[item]
      if (missing > 0) {
        let lot = 3 + (item * 13 + forecast * 11) % 41
        let amount = ((missing + lot - 1) / lot) * lot
        ordered[item] = amount % 1000003
        if (item > 0) {
          let mut requirement = 0
          let count = 1 + (item * 97 + forecast * 31) % 5
          while (requirement < count) {
            let component_id = (item * (17 + requirement * 31) + forecast * 19 + (item / 11) * 7) % item
            let units = 1 + (item * 31 + requirement * 7 + forecast) % 5
            let mut projected = required[component_id] + amount * units
            if (projected > 8000000) {
              projected = 8000000
            }
            required[component_id] = projected
            requirement = requirement + 1
          }
        }
      }
    }
    item = 0
    while (item < 512) {
      digest = mix(digest, ordered[item])
      item = item + 1
    }
    forecast = forecast + 1
  }
  return digest
}
