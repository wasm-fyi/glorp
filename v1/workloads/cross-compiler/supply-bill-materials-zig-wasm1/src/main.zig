var required: [512]i32 = @splat(0);
var stock: [512]i32 = @splat(0);
var ordered: [512]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Expands dependent purchase demand through a multi-tier bill of materials with lot rounding and stock offsets.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var forecast: i32 = 0;
  while (forecast < 40) {
    var item: i32 = 0;
    while (item < 512) {
      required[@intCast(item)] = 0;
      if (item > 463) {
        required[@intCast(item)] = 20 + @rem(((item * 71) + (forecast * 31)), 127);
      }
      stock[@intCast(item)] = @rem((((item * 31) + (@divTrunc(item, 19) * 17)) + (forecast * 43)), 93);
      ordered[@intCast(item)] = 0;
      item = item + 1;
    }
    item = 512;
    while (item > 0) {
      item = item - 1;
      const missing: i32 = required[@intCast(item)] - stock[@intCast(item)];
      if (missing > 0) {
        const lot: i32 = 3 + @rem(((item * 13) + (forecast * 11)), 41);
        const amount: i32 = @divTrunc(((missing + lot) - 1), lot) * lot;
        ordered[@intCast(item)] = @rem(amount, 1000003);
        if (item > 0) {
          var requirement: i32 = 0;
          const count: i32 = 1 + @rem(((item * 97) + (forecast * 31)), 5);
          while (requirement < count) {
            const component_id: i32 = @rem((((item * (17 + (requirement * 31))) + (forecast * 19)) + (@divTrunc(item, 11) * 7)), item);
            const units: i32 = 1 + @rem((((item * 31) + (requirement * 7)) + forecast), 5);
            var projected: i32 = required[@intCast(component_id)] + (amount * units);
            if (projected > 8000000) {
              projected = 8000000;
            }
            required[@intCast(component_id)] = projected;
            requirement = requirement + 1;
          }
        }
      }
    }
    item = 0;
    while (item < 512) {
      digest = mix(digest, ordered[@intCast(item)]);
      item = item + 1;
    }
    forecast = forecast + 1;
  }
  return digest;
}
