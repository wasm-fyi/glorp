var supply: [192]i32 = @splat(0);
var return_water: [192]i32 = @splat(0);
var demand: [192]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&supply, 0);
    @memset(&return_water, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Solves hot water delivery and return temperatures across a district ring with weather driven withdrawal.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var weather: i32 = 0;
  while (weather < 30) {
    resetWorkingSet();
    var node: i32 = 0;
    node = 0;
    while (node < 192) {
      supply[@intCast(node)] = 520 + @rem(((13 * node) + (31 * weather)), 270);
      demand[@intCast(node)] = 8 + @rem(((11 * node) + (5 * @divTrunc(weather, 3))), 83);
      node = node + 1;
    }
    var sweep: i32 = 0;
    while (sweep < 22) {
      node = 0;
      while (node < 192) {
        const inlet: i32 = supply[@intCast(@rem((node + 191), 192))];
        const outlet: i32 = @divTrunc((((3 * supply[@intCast(node)]) + inlet) + (4 * (780 - demand[@intCast(node)]))), 8);
        return_water[@intCast(node)] = @divTrunc(((3 * outlet) + return_water[@intCast(@rem((node + 1), 192))]), 4);
        supply[@intCast(node)] = outlet;
        node = node + 1;
      }
      sweep = sweep + 1;
    }
    node = 0;
    while (node < 192) {
      digest = mix(digest, ((supply[@intCast(node)] - return_water[@intCast(node)]) + 900));
      node = node + 1;
    }
    weather = weather + 1;
  }
  return digest;
}
