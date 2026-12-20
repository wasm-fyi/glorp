package main

parcel_keys: [2048]i32
parcel_weights: [2048]i32
sorted_keys: [2048]i32
sorted_weights: [2048]i32
buckets: [32]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Stable radix ordering and parcel weight reconciliation across 24 distribution centers.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  depot: i32 = 0
  for (depot < 24) {
    i: i32 = 0
    for (i < 2048) {
      destination: i32 = (i * i + depot * 13 + (i / 19) * 17) % 113
      service: i32 = (i * 13 + depot * 7 + i / 37) % 6
      parcel_keys[i] = 128 * service + destination
      parcel_weights[i] = (i * 31 + (i / 13) * 17 + depot * 13) % 983 + 17
      i = i + 1
    }
    radix: i32 = 1
    for (radix <= 32) {
      bucket: i32 = 0
      for (bucket < 32) {
        buckets[bucket] = 0
        bucket = bucket + 1
      }
      i = 0
      for (i < 2048) {
        pass_key: i32 = parcel_keys[i]
        bucket = (pass_key / radix) % 32
        buckets[bucket] = buckets[bucket] + 1
        i = i + 1
      }
      bucket = 0
      offset: i32 = 0
      for (bucket < 32) {
        count: i32 = buckets[bucket]
        buckets[bucket] = offset
        offset = offset + count
        bucket = bucket + 1
      }
      i = 0
      for (i < 2048) {
        pass_key: i32 = parcel_keys[i]
        bucket = (pass_key / radix) % 32
        offset = buckets[bucket]
        sorted_keys[offset] = parcel_keys[i]
        sorted_weights[offset] = parcel_weights[i]
        buckets[bucket] = offset + 1
        i = i + 1
      }
      i = 0
      for (i < 2048) {
        parcel_keys[i] = sorted_keys[i]
        parcel_weights[i] = sorted_weights[i]
        i = i + 1
      }
      radix = radix * 32
    }
    weight: i32 = 0
    prev: i32 = parcel_keys[0]
    i = 0
    for (i < 2048) {
      key: i32 = parcel_keys[i]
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
