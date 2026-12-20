var heads: [1024]i32 = @splat(0);
var links: [3072]i32 = @splat(0);
var sku: [3072]i32 = @splat(0);
var price: [3072]i32 = @splat(0);
var totals: [96]i32 = @splat(0);
var counts: [96]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&totals, 0);
    @memset(&counts, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Build-side chaining and grouped fact/dimension aggregation with duplicate keys.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var week: i32 = 0;
  while (week < 18) {
    var i: i32 = 0;
    while (i < 1024) {
      heads[@intCast(i)] = (-1);
      i = i + 1;
    }
    resetWorkingSet();
    i = 96;
    i = 0;
    while (i < 3072) {
      const key: i32 = @rem((((i * 853) + (@divTrunc(i, 9) * 149)) + (week * 67)), 2707);
      const slot: i32 = @rem((key * 677), 1024);
      sku[@intCast(i)] = key;
      price[@intCast(i)] = @rem(((i * 557) + (week * 17)), 1909) + 1;
      links[@intCast(i)] = heads[@intCast(slot)];
      heads[@intCast(slot)] = i;
      i = i + 1;
    }
    i = 0;
    while (i < 8192) {
      const key: i32 = @rem((((i * 619) + (@divTrunc(i, 21) * 411)) + (week * 107)), 3019);
      const quantity: i32 = @rem((i * 17), 23) + 1;
      var record: i32 = heads[@intCast(@rem((key * 677), 1024))];
      const region: i32 = @rem(@divTrunc(i, 63), 12);
      while (record >= 0) {
        if (sku[@intCast(record)] == key) {
          const group: i32 = (region * 8) + @rem(((record * 11) + week), 8);
          totals[@intCast(group)] = totals[@intCast(group)] + (price[@intCast(record)] * quantity);
          counts[@intCast(group)] = counts[@intCast(group)] + 1;
        }
        record = links[@intCast(record)];
      }
      i = i + 1;
    }
    i = 0;
    while (i < 96) {
      digest = mix(digest, totals[@intCast(i)]);
      digest = mix(digest, counts[@intCast(i)]);
      i = i + 1;
    }
    week = week + 1;
  }
  return digest;
}
