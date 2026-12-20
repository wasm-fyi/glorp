// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Stable radix ordering and parcel weight reconciliation across 24 distribution centers.
///|
pub fn benchmark() -> Int {
  let parcel_keys : FixedArray[Int] = FixedArray::make(2048, 0)
  let parcel_weights : FixedArray[Int] = FixedArray::make(2048, 0)
  let sorted_keys : FixedArray[Int] = FixedArray::make(2048, 0)
  let sorted_weights : FixedArray[Int] = FixedArray::make(2048, 0)
  let buckets : FixedArray[Int] = FixedArray::make(32, 0)
  let mut digest = 17
  let mut depot = 0
  while (depot < 24) {
    let mut i = 0
    while (i < 2048) {
      let destination = (i * i + depot * 13 + (i / 19) * 17) % 113
      let service = (i * 13 + depot * 7 + i / 37) % 6
      parcel_keys[i] = 128 * service + destination
      parcel_weights[i] = (i * 31 + (i / 13) * 17 + depot * 13) % 983 + 17
      i = i + 1
    }
    let mut radix = 1
    while (radix <= 32) {
      let mut bucket = 0
      while (bucket < 32) {
        buckets[bucket] = 0
        bucket = bucket + 1
      }
      i = 0
      while (i < 2048) {
        let pass_key = parcel_keys[i]
        bucket = (pass_key / radix) % 32
        buckets[bucket] = buckets[bucket] + 1
        i = i + 1
      }
      bucket = 0
      let mut offset = 0
      while (bucket < 32) {
        let count = buckets[bucket]
        buckets[bucket] = offset
        offset = offset + count
        bucket = bucket + 1
      }
      i = 0
      while (i < 2048) {
        let pass_key = parcel_keys[i]
        bucket = (pass_key / radix) % 32
        offset = buckets[bucket]
        sorted_keys[offset] = parcel_keys[i]
        sorted_weights[offset] = parcel_weights[i]
        buckets[bucket] = offset + 1
        i = i + 1
      }
      i = 0
      while (i < 2048) {
        parcel_keys[i] = sorted_keys[i]
        parcel_weights[i] = sorted_weights[i]
        i = i + 1
      }
      radix = radix * 32
    }
    let mut weight = 0
    let mut prev = parcel_keys[0]
    i = 0
    while (i < 2048) {
      let key = parcel_keys[i]
      if (key != prev) {
        digest = mix(digest, prev)
        digest = mix(digest, weight)
        weight = 0
        prev = key
      }
      weight = weight + parcel_weights[i]
      digest = mix(digest, parcel_weights[i])
      i = i + 1
    }
    digest = mix(digest, prev)
    digest = mix(digest, weight)
    depot = depot + 1
  }
  return digest
}
