var parcel_keys: [2048]i32 = @splat(0);
var parcel_weights: [2048]i32 = @splat(0);
var sorted_keys: [2048]i32 = @splat(0);
var sorted_weights: [2048]i32 = @splat(0);
var buckets: [32]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Stable radix ordering and parcel weight reconciliation across 24 distribution centers.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var depot: i32 = 0;
  while (depot < 24) {
    var i: i32 = 0;
    while (i < 2048) {
      const destination: i32 = @rem((((i * i) + (depot * 13)) + (@divTrunc(i, 19) * 17)), 113);
      const service: i32 = @rem((((i * 13) + (depot * 7)) + @divTrunc(i, 37)), 6);
      parcel_keys[@intCast(i)] = (128 * service) + destination;
      parcel_weights[@intCast(i)] = @rem((((i * 31) + (@divTrunc(i, 13) * 17)) + (depot * 13)), 983) + 17;
      i = i + 1;
    }
    var radix: i32 = 1;
    while (radix <= 32) {
      var bucket: i32 = 0;
      while (bucket < 32) {
        buckets[@intCast(bucket)] = 0;
        bucket = bucket + 1;
      }
      i = 0;
      while (i < 2048) {
        const pass_key: i32 = parcel_keys[@intCast(i)];
        bucket = @rem(@divTrunc(pass_key, radix), 32);
        buckets[@intCast(bucket)] = buckets[@intCast(bucket)] + 1;
        i = i + 1;
      }
      bucket = 0;
      var offset: i32 = 0;
      while (bucket < 32) {
        const count: i32 = buckets[@intCast(bucket)];
        buckets[@intCast(bucket)] = offset;
        offset = offset + count;
        bucket = bucket + 1;
      }
      i = 0;
      while (i < 2048) {
        const pass_key: i32 = parcel_keys[@intCast(i)];
        bucket = @rem(@divTrunc(pass_key, radix), 32);
        offset = buckets[@intCast(bucket)];
        sorted_keys[@intCast(offset)] = parcel_keys[@intCast(i)];
        sorted_weights[@intCast(offset)] = parcel_weights[@intCast(i)];
        buckets[@intCast(bucket)] = offset + 1;
        i = i + 1;
      }
      i = 0;
      while (i < 2048) {
        parcel_keys[@intCast(i)] = sorted_keys[@intCast(i)];
        parcel_weights[@intCast(i)] = sorted_weights[@intCast(i)];
        i = i + 1;
      }
      radix = radix * 32;
    }
    var weight: i32 = 0;
    var prev: i32 = parcel_keys[@intCast(0)];
    i = 0;
    while (i < 2048) {
      const key: i32 = parcel_keys[@intCast(i)];
      if (key != prev) {
        digest = mix(digest, prev);
        digest = mix(digest, weight);
        weight = 0;
        prev = key;
      }
      weight = weight + parcel_weights[@intCast(i)];
      digest = mix(digest, parcel_weights[@intCast(i)]);
      i = i + 1;
    }
    digest = mix(digest, prev);
    digest = mix(digest, weight);
    depot = depot + 1;
  }
  return digest;
}
