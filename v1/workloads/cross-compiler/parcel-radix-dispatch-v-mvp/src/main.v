module main

__global (
    parcel_keys []int
    parcel_weights []int
    sorted_keys []int
    sorted_weights []int
    buckets []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Stable radix ordering and parcel weight reconciliation across 24 distribution centers.
@[export: 'benchmark']
fn benchmark() int {
    if parcel_keys.len == 0 {
        parcel_keys = []int{len: 2048, init: 0}
    }
    if parcel_weights.len == 0 {
        parcel_weights = []int{len: 2048, init: 0}
    }
    if sorted_keys.len == 0 {
        sorted_keys = []int{len: 2048, init: 0}
    }
    if sorted_weights.len == 0 {
        sorted_weights = []int{len: 2048, init: 0}
    }
    if buckets.len == 0 {
        buckets = []int{len: 32, init: 0}
    }
  mut digest := 17
  mut depot := 0
  for depot < 24 {
    mut i := 0
    for i < 2048 {
      mut destination := (i * i + depot * 13 + (i / 19) * 17) % 113
      mut service := (i * 13 + depot * 7 + i / 37) % 6
      parcel_keys[i] = 128 * service + destination
      parcel_weights[i] = (i * 31 + (i / 13) * 17 + depot * 13) % 983 + 17
      i = i + 1
    }
    mut radix := 1
    for radix <= 32 {
      mut bucket := 0
      for bucket < 32 {
        buckets[bucket] = 0
        bucket = bucket + 1
      }
      i = 0
      for i < 2048 {
        mut pass_key := parcel_keys[i]
        bucket = (pass_key / radix) % 32
        buckets[bucket] = buckets[bucket] + 1
        i = i + 1
      }
      bucket = 0
      mut offset := 0
      for bucket < 32 {
        mut count := buckets[bucket]
        buckets[bucket] = offset
        offset = offset + count
        bucket = bucket + 1
      }
      i = 0
      for i < 2048 {
        mut pass_key := parcel_keys[i]
        bucket = (pass_key / radix) % 32
        offset = buckets[bucket]
        sorted_keys[offset] = parcel_keys[i]
        sorted_weights[offset] = parcel_weights[i]
        buckets[bucket] = offset + 1
        i = i + 1
      }
      i = 0
      for i < 2048 {
        parcel_keys[i] = sorted_keys[i]
        parcel_weights[i] = sorted_weights[i]
        i = i + 1
      }
      radix = radix * 32
    }
    mut weight := 0
    mut prev := parcel_keys[0]
    i = 0
    for i < 2048 {
      mut key := parcel_keys[i]
      if key != prev {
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
