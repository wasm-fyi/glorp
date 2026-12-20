// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Plans minimum-cost fleet charging with next-cheaper station indexes and a hard battery capacity.
///|
pub fn benchmark() -> Int {
  let energy : FixedArray[Int] = FixedArray::make(192, 0)
  let price : FixedArray[Int] = FixedArray::make(193, 0)
  let cheaper : FixedArray[Int] = FixedArray::make(193, 0)
  let station_stack : FixedArray[Int] = FixedArray::make(193, 0)
  let mut digest = 17
  let mut route = 0
  while (route < 32) {
    let mut i = 0
    let capacity = 30 + route % 11
    while (i < 192) {
      energy[i] = 2 + (i * 17 + route * 11 + (i / 9) * 23) % 13
      price[i] = 3 + (i * 31 + route * 23 + (i / 11) * 17) % 113
      i = i + 1
    }
    price[192] = 0
    station_stack[0] = 192
    let mut used = 1
    i = 192
    while (i > 0) {
      i = i - 1
      let mut dropping = 1
      while (used > 0 && dropping > 0) {
        let ahead = station_stack[used - 1]
        if (price[ahead] >= price[i]) {
          used = used - 1
        } else {
          dropping = 0
        }
      }
      cheaper[i] = station_stack[used - 1]
      station_stack[used] = i
      used = used + 1
    }
    let mut stored = 0
    let mut expense = 0
    i = 0
    while (i < 192) {
      let mut desired = 0
      let mut j = i
      while (j < cheaper[i] && desired < capacity) {
        desired = desired + energy[j]
        j = j + 1
      }
      if (desired > capacity) {
        desired = capacity
      }
      if (desired > stored) {
        expense = expense + (desired - stored) * price[i]
        stored = desired
      }
      stored = stored - energy[i]
      i = i + 1
    }
    digest = mix(digest, expense)
    route = route + 1
  }
  return digest
}
