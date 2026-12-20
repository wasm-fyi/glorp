var keys: [3072]i32 = @splat(0);
var clocks: [3072]i32 = @splat(0);
var entries: [3072]i32 = @splat(0);
var heads: [3]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Reconciles three ordered catalog replicas using revision precedence, deletion tombstones and streamed checksums.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var shard: i32 = 0;
  while (shard < 32) {
    var replica: i32 = 0;
    while (replica < 3) {
      heads[@intCast(replica)] = 0;
      var key: i32 = 0;
      var index: i32 = 0;
      while (index < 1024) {
        key = key + @rem((((index * 29) + (shard * 13)) + (replica * 7)), 4);
        const offset: i32 = (replica * 1024) + index;
        keys[@intCast(offset)] = key;
        clocks[@intCast(offset)] = 1 + @rem(((((key * 17) + (index * 37)) + (shard * 13)) + (replica * 23)), 213);
        entries[@intCast(offset)] = @rem((((key * 13) + (index * 19)) + (replica * 31)), 107);
        if (@rem(((key + (replica * 7)) + index), 11) == 0) {
          entries[@intCast(offset)] = 0;
        }
        index = index + 1;
      }
      replica = replica + 1;
    }
    var pending: i32 = 1;
    while (pending > 0) {
      var key: i32 = 8192;
      replica = 0;
      while (replica < 3) {
        const cursor: i32 = heads[@intCast(replica)];
        if (cursor < 1024) {
          const offset: i32 = (replica * 1024) + cursor;
          if (keys[@intCast(offset)] < key) {
            key = keys[@intCast(offset)];
          }
        }
        replica = replica + 1;
      }
      if (key == 8192) {
        pending = 0;
      } else {
        var winning_clock: i32 = 0;
        var winning_value: i32 = 0;
        replica = 0;
        while (replica < 3) {
          var cursor: i32 = heads[@intCast(replica)];
          var reading: i32 = 1;
          while ((cursor < 1024 and reading > 0)) {
            const offset: i32 = (replica * 1024) + cursor;
            if (keys[@intCast(offset)] == key) {
              if (clocks[@intCast(offset)] >= winning_clock) {
                winning_clock = clocks[@intCast(offset)];
                winning_value = entries[@intCast(offset)];
              }
              cursor = cursor + 1;
            } else {
              reading = 0;
            }
          }
          heads[@intCast(replica)] = cursor;
          replica = replica + 1;
        }
        if (winning_value > 0) {
          digest = mix(digest, key);
          digest = mix(digest, ((winning_clock * 113) + winning_value));
        }
      }
    }
    digest = mix(digest, shard);
    shard = shard + 1;
  }
  return digest;
}
