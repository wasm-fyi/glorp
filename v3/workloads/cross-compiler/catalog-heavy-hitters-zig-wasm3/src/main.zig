var keys: [15]i32 = @splat(0);
var scores: [15]i32 = @splat(0);
var exact: [15]i32 = @splat(0);
var orders: [19200]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Detects heavy-selling catalog items with a bounded Misra-Gries candidate set and an exact reconciliation pass.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var market: i32 = 0;
  while (market < 24) {
    var slot: i32 = 0;
    while (slot < 15) {
      keys[@intCast(slot)] = 0;
      scores[@intCast(slot)] = 0;
      exact[@intCast(slot)] = 0;
      slot = slot + 1;
    }
    var order: i32 = 0;
    while (order < 19200) {
      var sku: i32 = @rem((((order * 83) + (@divTrunc(order, 91) * 31)) + (market * 37)), 8192);
      const channel: i32 = @rem((((order * 31) + (@divTrunc(order, 41) * 9)) + (market * 11)), 89);
      if (channel < 35) {
        sku = @rem(((market * 11) + (@rem(channel, 3) * 79)), 8192);
      } else if (channel < 51) {
        sku = @rem(((market * 13) + (@rem(channel, 5) * 7)), 8192);
      }
      orders[@intCast(order)] = sku;
      var vacancy: i32 = 15;
      var match_slot: i32 = 15;
      slot = 0;
      while (slot < 15) {
        if ((scores[@intCast(slot)] == 0 and vacancy == 15)) {
          vacancy = slot;
        }
        if ((scores[@intCast(slot)] > 0 and keys[@intCast(slot)] == sku)) {
          match_slot = slot;
        }
        slot = slot + 1;
      }
      if (match_slot < 15) {
        scores[@intCast(match_slot)] = scores[@intCast(match_slot)] + 1;
      } else if (vacancy < 15) {
        scores[@intCast(vacancy)] = 1;
        keys[@intCast(vacancy)] = sku;
      } else {
        slot = 0;
        while (slot < 15) {
          scores[@intCast(slot)] = scores[@intCast(slot)] - 1;
          slot = slot + 1;
        }
      }
      order = order + 1;
    }
    order = 0;
    while (order < 19200) {
      slot = 0;
      while (slot < 15) {
        if ((scores[@intCast(slot)] > 0 and keys[@intCast(slot)] == orders[@intCast(order)])) {
          exact[@intCast(slot)] = exact[@intCast(slot)] + 1;
        }
        slot = slot + 1;
      }
      order = order + 1;
    }
    var cutoff: i32 = 0;
    var emitted: i32 = 1;
    while (emitted > 0) {
      var winner: i32 = 8192;
      var count: i32 = 0;
      slot = 0;
      while (slot < 15) {
        if ((exact[@intCast(slot)] > 1200 and keys[@intCast(slot)] >= cutoff and keys[@intCast(slot)] < winner)) {
          winner = keys[@intCast(slot)];
          count = exact[@intCast(slot)];
        }
        slot = slot + 1;
      }
      if (winner < 8192) {
        digest = mix(digest, winner);
        digest = mix(digest, count);
        cutoff = winner + 1;
      } else {
        emitted = 0;
      }
    }
    digest = mix(digest, market);
    market = market + 1;
  }
  return digest;
}
