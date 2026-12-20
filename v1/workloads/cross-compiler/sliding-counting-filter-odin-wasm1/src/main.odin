package main

recent: [384]i32
exact: [4096]i32
hashed: [1024]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Tracks duplicate sensor sessions with three counting-filter projections and an exact active-window audit.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  site: i32 = 0
  for (site < 30) {
    pos: i32 = 0
    for (pos < 1024) {
      hashed[pos] = 0
      pos = pos + 1
    }
    pos = 0
    for (pos < 4096) {
      exact[pos] = 0
      pos = pos + 1
    }
    packet: i32 = 0
    predicted: i32 = 0
    duplicate: i32 = 0
    false_positive: i32 = 0
    for (packet < 8192) {
      slot: i32 = packet % 384
      if (packet >= 384) {
        previous_id: i32 = recent[slot]
        a: i32 = (previous_id * 73 + (previous_id / 13) * 31 + site * 29) % 1024
        b: i32 = (previous_id * 19 + (previous_id / 31) * 47 + site * 17) % 1024
        c: i32 = (previous_id * 47 + (previous_id / 11) * 73 + site * 13) % 1024
        hashed[a] = hashed[a] - 1
        hashed[b] = hashed[b] - 1
        hashed[c] = hashed[c] - 1
        exact[previous_id] = exact[previous_id] - 1
      }
      device_id: i32 = (packet * 193 + (packet / 17) * 71 + site * 83) % 4096
      if ((packet * 71 + site * 29) % 83 < 34) {
        device_id = (packet * 53 + (packet / 23) * 71 + site * 17) % 384
      }
      a: i32 = (device_id * 73 + (device_id / 13) * 31 + site * 29) % 1024
      b: i32 = (device_id * 19 + (device_id / 31) * 47 + site * 17) % 1024
      c: i32 = (device_id * 47 + (device_id / 11) * 73 + site * 13) % 1024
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
