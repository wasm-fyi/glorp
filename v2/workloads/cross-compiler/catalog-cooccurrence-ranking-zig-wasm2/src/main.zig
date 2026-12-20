var cooccurrence: [16384]i32 = @splat(0);
var basket: [12]i32 = @splat(0);
var priority: [128]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&cooccurrence, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Builds an item co-occurrence index for basket data and selects top related items for each stocked product.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var period: i32 = 0;
  while (period < 22) {
    resetWorkingSet();
    var pos: i32 = 16384;
    var transaction: i32 = 0;
    while (transaction < 640) {
      const count: i32 = 4 + @rem(((transaction * 19) + (period * 31)), 9);
      var item: i32 = 0;
      while (item < count) {
        const family: i32 = @rem((((transaction * 71) + (@divTrunc(transaction, 17) * 13)) + (period * 41)), 16);
        basket[@intCast(item)] = (family * 8) + @rem((((transaction * (7 + item)) + (@divTrunc(item, 3) * 13)) + (period * 19)), 8);
        if (@rem(item, 4) == 0) {
          basket[@intCast(item)] = @rem((((transaction * 97) + (item * 71)) + (period * 19)), 128);
        }
        item = item + 1;
      }
      item = 0;
      while (item < count) {
        const first: i32 = basket[@intCast(item)];
        var next: i32 = item + 1;
        while (next < count) {
          const second: i32 = basket[@intCast(next)];
          if (first != second) {
            pos = (first * 128) + second;
            cooccurrence[@intCast(pos)] = cooccurrence[@intCast(pos)] + 1;
            pos = (second * 128) + first;
            cooccurrence[@intCast(pos)] = cooccurrence[@intCast(pos)] + 1;
          }
          next = next + 1;
        }
        item = item + 1;
      }
      transaction = transaction + 1;
    }
    var sku: i32 = 0;
    while (sku < 128) {
      var other: i32 = 0;
      while (other < 128) {
        priority[@intCast(other)] = cooccurrence[@intCast(((sku * 128) + other))];
        other = other + 1;
      }
      var index: i32 = 0;
      while (index < 6) {
        var selected: i32 = 0;
        other = 1;
        while (other < 128) {
          if (priority[@intCast(other)] > priority[@intCast(selected)]) {
            selected = other;
          }
          other = other + 1;
        }
        digest = mix(digest, selected);
        digest = mix(digest, priority[@intCast(selected)]);
        priority[@intCast(selected)] = (-1);
        index = index + 1;
      }
      sku = sku + 1;
    }
    period = period + 1;
  }
  return digest;
}
