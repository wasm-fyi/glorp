{.push checks: off.}

var parcel_keys: array[2048, int32]
var parcel_weights: array[2048, int32]
var sorted_keys: array[2048, int32]
var sorted_weights: array[2048, int32]
var buckets: array[32, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Stable radix ordering and parcel weight reconciliation across 24 distribution centers.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var depot: int32 = 0
  while (depot < 24):
    var i: int32 = 0
    while (i < 2048):
      var destination: int32 = (i * i + depot * 13 + (i div 19) * 17) mod 113
      var service: int32 = (i * 13 + depot * 7 + i div 37) mod 6
      parcel_keys[i] = 128 * service + destination
      parcel_weights[i] = (i * 31 + (i div 13) * 17 + depot * 13) mod 983 + 17
      i = i + 1
    var radix: int32 = 1
    while (radix <= 32):
      var bucket: int32 = 0
      while (bucket < 32):
        buckets[bucket] = 0
        bucket = bucket + 1
      i = 0
      while (i < 2048):
        var pass_key: int32 = parcel_keys[i]
        bucket = (pass_key div radix) mod 32
        buckets[bucket] = buckets[bucket] + 1
        i = i + 1
      bucket = 0
      var offset: int32 = 0
      while (bucket < 32):
        var count: int32 = buckets[bucket]
        buckets[bucket] = offset
        offset = offset + count
        bucket = bucket + 1
      i = 0
      while (i < 2048):
        var pass_key: int32 = parcel_keys[i]
        bucket = (pass_key div radix) mod 32
        offset = buckets[bucket]
        sorted_keys[offset] = parcel_keys[i]
        sorted_weights[offset] = parcel_weights[i]
        buckets[bucket] = offset + 1
        i = i + 1
      i = 0
      while (i < 2048):
        parcel_keys[i] = sorted_keys[i]
        parcel_weights[i] = sorted_weights[i]
        i = i + 1
      radix = radix * 32
    var weight: int32 = 0
    var prev: int32 = parcel_keys[0]
    i = 0
    while (i < 2048):
      var key: int32 = parcel_keys[i]
      if (key != prev):
        digest = mix(digest, prev)
        digest = mix(digest, weight)
        weight = 0
        prev = key
      weight = weight + parcel_weights[i]
      digest = mix(digest, parcel_weights[i])
      i = i + 1
    digest = mix(digest, prev)
    digest = mix(digest, weight)
    depot = depot + 1
  return digest
