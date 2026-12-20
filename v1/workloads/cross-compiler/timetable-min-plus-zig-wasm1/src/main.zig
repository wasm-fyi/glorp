var interchange: [4096]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Computes minimum interchange costs for every pair of stops across commuter timetable snapshots.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var snapshot: i32 = 0;
  while (snapshot < 16) {
    var pos: i32 = 0;
    while (pos < 4096) {
      const origin: i32 = @divTrunc(pos, 64);
      const destination: i32 = @rem(pos, 64);
      var weight: i32 = 8192;
      if (origin == destination) {
        weight = 0;
      } else if (@rem((((origin * 17) + (destination * 31)) + (snapshot * 13)), 97) < 10) {
        weight = 1 + @rem(((pos * 29) + (snapshot * 43)), 149);
      } else if (destination == @rem((origin + 1), 64)) {
        weight = 8 + @rem((origin + snapshot), 23);
      }
      interchange[@intCast(pos)] = weight;
      pos = pos + 1;
    }
    var via: i32 = 0;
    while (via < 64) {
      var origin: i32 = 0;
      while (origin < 64) {
        const first_leg: i32 = interchange[@intCast(((origin * 64) + via))];
        var destination: i32 = 0;
        while (destination < 64) {
          pos = (origin * 64) + destination;
          const cost: i32 = first_leg + interchange[@intCast(((via * 64) + destination))];
          if (cost < interchange[@intCast(pos)]) {
            interchange[@intCast(pos)] = cost;
          }
          destination = destination + 1;
        }
        origin = origin + 1;
      }
      via = via + 1;
    }
    pos = 0;
    while (pos < 4096) {
      digest = mix(digest, interchange[@intCast(pos)]);
      pos = pos + 1;
    }
    snapshot = snapshot + 1;
  }
  return digest;
}
