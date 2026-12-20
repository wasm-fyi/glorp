// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Tracks duplicate sensor sessions with three counting-filter projections and an exact active-window audit.
///|
pub fn benchmark() -> Int {
  let recent : FixedArray[Int] = FixedArray::make(384, 0)
  let exact : FixedArray[Int] = FixedArray::make(4096, 0)
  let hashed : FixedArray[Int] = FixedArray::make(1024, 0)
  let mut digest = 17
  let mut site = 0
  while (site < 30) {
    let mut pos = 0
    while (pos < 1024) {
      hashed[pos] = 0
      pos = pos + 1
    }
    pos = 0
    while (pos < 4096) {
      exact[pos] = 0
      pos = pos + 1
    }
    let mut packet = 0
    let mut predicted = 0
    let mut duplicate = 0
    let mut false_positive = 0
    while (packet < 8192) {
      let slot = packet % 384
      if (packet >= 384) {
        let previous_id = recent[slot]
        let a = (previous_id * 73 + (previous_id / 13) * 31 + site * 29) % 1024
        let b = (previous_id * 19 + (previous_id / 31) * 47 + site * 17) % 1024
        let c = (previous_id * 47 + (previous_id / 11) * 73 + site * 13) % 1024
        hashed[a] = hashed[a] - 1
        hashed[b] = hashed[b] - 1
        hashed[c] = hashed[c] - 1
        exact[previous_id] = exact[previous_id] - 1
      }
      let mut device_id = (packet * 193 + (packet / 17) * 71 + site * 83) % 4096
      if ((packet * 71 + site * 29) % 83 < 34) {
        device_id = (packet * 53 + (packet / 23) * 71 + site * 17) % 384
      }
      let a = (device_id * 73 + (device_id / 13) * 31 + site * 29) % 1024
      let b = (device_id * 19 + (device_id / 31) * 47 + site * 17) % 1024
      let c = (device_id * 47 + (device_id / 11) * 73 + site * 13) % 1024
      if (hashed[a] > 0 && hashed[b] > 0 && hashed[c] > 0) {
        predicted = predicted + 1
        if (exact[device_id] == 0) {
          false_positive = false_positive + 1
        }
      }
      if (exact[device_id] > 0) {
        duplicate = duplicate + 1
      }
      hashed[a] = hashed[a] + 1
      hashed[b] = hashed[b] + 1
      hashed[c] = hashed[c] + 1
      exact[device_id] = exact[device_id] + 1
      recent[slot] = device_id
      if (packet % 67 == 0) {
        digest = mix(digest, predicted)
        digest = mix(digest, duplicate)
        digest = mix(digest, false_positive)
      }
      packet = packet + 1
    }
    digest = mix(digest, predicted)
    digest = mix(digest, duplicate)
    digest = mix(digest, false_positive)
    site = site + 1
  }
  return digest
}
