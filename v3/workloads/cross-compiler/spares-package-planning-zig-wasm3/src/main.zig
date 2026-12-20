var optimal: [769]i32 = @splat(0);
var pending_cost: [769]i32 = @splat(0);
var picks: [3845]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Finds minimum shipping cost across spare-part package types with stock limits and demand bands.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var center: i32 = 0;
  while (center < 28) {
    var demand: i32 = 0;
    while (demand <= 768) {
      optimal[@intCast(demand)] = 999999;
      demand = demand + 1;
    }
    optimal[@intCast(0)] = 0;
    var pack_kind: i32 = 0;
    while (pack_kind < 5) {
      const units: i32 = 11 + @rem(((pack_kind * 23) + (center * 7)), 43);
      const postage: i32 = (units * (4 + pack_kind)) + @rem(((center * 31) + (pack_kind * 19)), 53);
      const stock: i32 = 6 + @rem(((center * 17) + (pack_kind * 23)), 12);
      demand = 0;
      while (demand <= 768) {
        var count: i32 = 0;
        var balance: i32 = demand;
        var best: i32 = 999999;
        var best_count: i32 = 0;
        while ((balance >= 0 and count <= stock)) {
          const proposed: i32 = optimal[@intCast(balance)] + (count * postage);
          if (proposed < best) {
            best = proposed;
            best_count = count;
          }
          balance = balance - units;
          count = count + 1;
        }
        pending_cost[@intCast(demand)] = best;
        picks[@intCast(((pack_kind * 769) + demand))] = best_count;
        demand = demand + 1;
      }
      demand = 0;
      while (demand <= 768) {
        optimal[@intCast(demand)] = pending_cost[@intCast(demand)];
        demand = demand + 1;
      }
      pack_kind = pack_kind + 1;
    }
    var index: i32 = 0;
    while (index < 80) {
      demand = 60 + @rem(((index * 17) + (center * 13)), 654);
      var candidate: i32 = demand;
      var chosen: i32 = demand;
      var min_cost: i32 = 999999;
      while (candidate <= (demand + 24)) {
        const fee: i32 = optimal[@intCast(candidate)] + (13 * (candidate - demand));
        if (fee < min_cost) {
          min_cost = fee;
          chosen = candidate;
        }
        candidate = candidate + 1;
      }
      digest = mix(digest, min_cost);
      digest = mix(digest, chosen);
      if (min_cost < 999999) {
        pack_kind = 5;
        while (pack_kind > 0) {
          pack_kind = pack_kind - 1;
          const count: i32 = picks[@intCast(((pack_kind * 769) + chosen))];
          digest = mix(digest, count);
          const units: i32 = 11 + @rem(((pack_kind * 23) + (center * 7)), 43);
          chosen = chosen - (count * units);
        }
      }
      index = index + 1;
    }
    center = center + 1;
  }
  return digest;
}
