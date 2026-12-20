// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Build-side chaining and grouped fact/dimension aggregation with duplicate keys.
///|
pub fn benchmark() -> Int {
  let heads : FixedArray[Int] = FixedArray::make(1024, 0)
  let links : FixedArray[Int] = FixedArray::make(3072, 0)
  let sku : FixedArray[Int] = FixedArray::make(3072, 0)
  let price : FixedArray[Int] = FixedArray::make(3072, 0)
  let totals : FixedArray[Int] = FixedArray::make(96, 0)
  let counts : FixedArray[Int] = FixedArray::make(96, 0)
  let mut digest = 17
  let mut week = 0
  while (week < 18) {
    let mut i = 0
    while (i < 1024) {
      heads[i] = -1
      i = i + 1
    }
    i = 0
    while (i < 96) {
      totals[i] = 0
      counts[i] = 0
      i = i + 1
    }
    i = 0
    while (i < 3072) {
      let key = (i * 853 + (i / 9) * 149 + week * 67) % 2707
      let slot = (key * 677) % 1024
      sku[i] = key
      price[i] = (i * 557 + week * 17) % 1909 + 1
      links[i] = heads[slot]
      heads[slot] = i
      i = i + 1
    }
    i = 0
    while (i < 8192) {
      let key = (i * 619 + (i / 21) * 411 + week * 107) % 3019
      let quantity = ((i * 17) % 23) + 1
      let mut record = heads[(key * 677) % 1024]
      let region = (i / 63) % 12
      while (record >= 0) {
        if (sku[record] == key) {
          let group = region * 8 + (record * 11 + week) % 8
          totals[group] = totals[group] + price[record] * quantity
          counts[group] = counts[group] + 1
        }
        record = links[record]
      }
      i = i + 1
    }
    i = 0
    while (i < 96) {
      digest = mix(digest, totals[i])
      digest = mix(digest, counts[i])
      i = i + 1
    }
    week = week + 1
  }
  return digest
}
