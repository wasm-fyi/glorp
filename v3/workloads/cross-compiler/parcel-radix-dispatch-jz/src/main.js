// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Stable radix ordering and parcel weight reconciliation across 24 distribution centers.
const parcel_keys = new Int32Array(2048)
const parcel_weights = new Int32Array(2048)
const sorted_keys = new Int32Array(2048)
const sorted_weights = new Int32Array(2048)
const buckets = new Int32Array(32)

function __workloadChecksum() {
  let digest = 17
  let depot = 0
  while (depot < 24) {
    let i = 0
    while (i < 2048) {
      let destination = (i * i + depot * 13 + (Math.trunc(i/19)) * 17) % 113
      let service = (i * 13 + depot * 7 + Math.trunc(i/37)) % 6
      parcel_keys[i] = 128 * service + destination
      parcel_weights[i] = (i * 31 + (Math.trunc(i/13)) * 17 + depot * 13) % 983 + 17
      i = i + 1
    }
    let radix = 1
    while (radix <= 32) {
      let bucket = 0
      while (bucket < 32) {
        buckets[bucket] = 0
        bucket = bucket + 1
      }
      i = 0
      while (i < 2048) {
        let pass_key = parcel_keys[i]
        bucket = (Math.trunc(pass_key/radix)) % 32
        buckets[bucket] = buckets[bucket] + 1
        i = i + 1
      }
      bucket = 0
      let offset = 0
      while (bucket < 32) {
        let count = buckets[bucket]
        buckets[bucket] = offset
        offset = offset + count
        bucket = bucket + 1
      }
      i = 0
      while (i < 2048) {
        let pass_key = parcel_keys[i]
        bucket = (Math.trunc(pass_key/radix)) % 32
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
    let weight = 0
    let prev = parcel_keys[0]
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


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
