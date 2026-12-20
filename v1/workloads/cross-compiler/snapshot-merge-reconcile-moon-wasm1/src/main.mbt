// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Reconciles three ordered catalog replicas using revision precedence, deletion tombstones and streamed checksums.
///|
pub fn benchmark() -> Int {
  let keys : FixedArray[Int] = FixedArray::make(3072, 0)
  let clocks : FixedArray[Int] = FixedArray::make(3072, 0)
  let entries : FixedArray[Int] = FixedArray::make(3072, 0)
  let heads : FixedArray[Int] = FixedArray::make(3, 0)
  let mut digest = 17
  let mut shard = 0
  while (shard < 32) {
    let mut replica = 0
    while (replica < 3) {
      heads[replica] = 0
      let mut key = 0
      let mut index = 0
      while (index < 1024) {
        key = key + (index * 29 + shard * 13 + replica * 7) % 4
        let offset = replica * 1024 + index
        keys[offset] = key
        clocks[offset] = 1 + (key * 17 + index * 37 + shard * 13 + replica * 23) % 213
        entries[offset] = (key * 13 + index * 19 + replica * 31) % 107
        if ((key + replica * 7 + index) % 11 == 0) {
          entries[offset] = 0
        }
        index = index + 1
      }
      replica = replica + 1
    }
    let mut pending = 1
    while (pending > 0) {
      let mut key = 8192
      replica = 0
      while (replica < 3) {
        let cursor = heads[replica]
        if (cursor < 1024) {
          let offset = replica * 1024 + cursor
          if (keys[offset] < key) {
            key = keys[offset]
          }
        }
        replica = replica + 1
      }
      if (key == 8192) {
        pending = 0
      } else {
        let mut winning_clock = 0
        let mut winning_value = 0
        replica = 0
        while (replica < 3) {
          let mut cursor = heads[replica]
          let mut reading = 1
          while (cursor < 1024 && reading > 0) {
            let offset = replica * 1024 + cursor
            if (keys[offset] == key) {
              if (clocks[offset] >= winning_clock) {
                winning_clock = clocks[offset]
                winning_value = entries[offset]
              }
              cursor = cursor + 1
            } else {
              reading = 0
            }
          }
          heads[replica] = cursor
          replica = replica + 1
        }
        if (winning_value > 0) {
          digest = mix(digest, key)
          digest = mix(digest, winning_clock * 113 + winning_value)
        }
      }
    }
    digest = mix(digest, shard)
    shard = shard + 1
  }
  return digest
}
