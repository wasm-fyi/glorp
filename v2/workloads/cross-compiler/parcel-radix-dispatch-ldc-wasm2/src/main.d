module workload;

// Fold benchmark outputs in the same order as the independent model.
private int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Stable radix ordering and parcel weight reconciliation across 24 distribution centers.
private int[2048] parcel_keys;
private int[2048] parcel_weights;
private int[2048] sorted_keys;
private int[2048] sorted_weights;
private int[32] buckets;
pragma(inline, false) private void resetWorkingSet() {
    buckets[] = 0;
}

extern(C) int benchmark() {
  int digest = 17;
  int depot = 0;
  while (depot < 24) {
    int i = 0;
    while (i < 2048) {
      int destination = (i * i + depot * 13 + (i / 19) * 17) % 113;
      int service = (i * 13 + depot * 7 + i / 37) % 6;
      parcel_keys[i] = 128 * service + destination;
      parcel_weights[i] = (i * 31 + (i / 13) * 17 + depot * 13) % 983 + 17;
      i = i + 1;
    }
    int radix = 1;
    while (radix <= 32) {
      resetWorkingSet();
      int bucket = 32;
      i = 0;
      while (i < 2048) {
        int pass_key = parcel_keys[i];
        bucket = (pass_key / radix) % 32;
        buckets[bucket] = buckets[bucket] + 1;
        i = i + 1;
      }
      bucket = 0;
      int offset = 0;
      while (bucket < 32) {
        int count = buckets[bucket];
        buckets[bucket] = offset;
        offset = offset + count;
        bucket = bucket + 1;
      }
      i = 0;
      while (i < 2048) {
        int pass_key = parcel_keys[i];
        bucket = (pass_key / radix) % 32;
        offset = buckets[bucket];
        sorted_keys[offset] = parcel_keys[i];
        sorted_weights[offset] = parcel_weights[i];
        buckets[bucket] = offset + 1;
        i = i + 1;
      }
      i = 0;
      while (i < 2048) {
        parcel_keys[i] = sorted_keys[i];
        parcel_weights[i] = sorted_weights[i];
        i = i + 1;
      }
      radix = radix * 32;
    }
    int weight = 0;
    int prev = parcel_keys[0];
    i = 0;
    while (i < 2048) {
      int key = parcel_keys[i];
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
