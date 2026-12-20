// Fold benchmark outputs in the same order as the independent model.
function mix(digest: i32, value: i32): i32 {
  return (digest * 31 + value) % 16777213;
}

// Stable radix ordering and parcel weight reconciliation across 24 distribution centers.
const parcel_keys = new StaticArray<i32>(2048);
const parcel_weights = new StaticArray<i32>(2048);
const sorted_keys = new StaticArray<i32>(2048);
const sorted_weights = new StaticArray<i32>(2048);
const buckets = new StaticArray<i32>(32);
export function benchmark(): i32 {
  let digest = 17;
  let depot = 0;
  while (depot < 24) {
    let i = 0;
    while (i < 2048) {
      let destination = (i * i + depot * 13 + (i / 19) * 17) % 113;
      let service = (i * 13 + depot * 7 + i / 37) % 6;
      parcel_keys[i] = 128 * service + destination;
      parcel_weights[i] = (i * 31 + (i / 13) * 17 + depot * 13) % 983 + 17;
      i = i + 1;
    }
    let radix = 1;
    while (radix <= 32) {
      memory.fill(changetype<usize>(buckets), 0, 32 * 4);
      let bucket = 32;
      i = 0;
      while (i < 2048) {
        let pass_key = parcel_keys[i];
        bucket = (pass_key / radix) % 32;
        buckets[bucket] = buckets[bucket] + 1;
        i = i + 1;
      }
      bucket = 0;
      let offset = 0;
      while (bucket < 32) {
        let count = buckets[bucket];
        buckets[bucket] = offset;
        offset = offset + count;
        bucket = bucket + 1;
      }
      i = 0;
      while (i < 2048) {
        let pass_key = parcel_keys[i];
        bucket = (pass_key / radix) % 32;
        offset = buckets[bucket];
        sorted_keys[offset] = parcel_keys[i];
        sorted_weights[offset] = parcel_weights[i];
        buckets[bucket] = offset + 1;
        i = i + 1;
      }
      memory.copy(changetype<usize>(parcel_keys), changetype<usize>(sorted_keys), 2048 * 4);
      memory.copy(changetype<usize>(parcel_weights), changetype<usize>(sorted_weights), 2048 * 4);
      i = 2048;
      radix = radix * 32;
    }
    let weight = 0;
    let prev = parcel_keys[0];
    i = 0;
    while (i < 2048) {
      let key = parcel_keys[i];
      if (key != prev) {
        digest = mix(digest, prev);
        digest = mix(digest, weight);
        weight = 0;
        prev = key;
      }
      weight = weight + parcel_weights[i];
      digest = mix(digest, parcel_weights[i]);
      i = i + 1;
    }
    digest = mix(digest, prev);
    digest = mix(digest, weight);
    depot = depot + 1;
  }
  return digest;
}
