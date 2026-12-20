var energy: [192]i32 = @splat(0);
var price: [193]i32 = @splat(0);
var cheaper: [193]i32 = @splat(0);
var station_stack: [193]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Plans minimum-cost fleet charging with next-cheaper station indexes and a hard battery capacity.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var route: i32 = 0;
  while (route < 32) {
    var i: i32 = 0;
    const capacity: i32 = 30 + @rem(route, 11);
    while (i < 192) {
      energy[@intCast(i)] = 2 + @rem((((i * 17) + (route * 11)) + (@divTrunc(i, 9) * 23)), 13);
      price[@intCast(i)] = 3 + @rem((((i * 31) + (route * 23)) + (@divTrunc(i, 11) * 17)), 113);
      i = i + 1;
    }
    price[@intCast(192)] = 0;
    station_stack[@intCast(0)] = 192;
    var used: i32 = 1;
    i = 192;
    while (i > 0) {
      i = i - 1;
      var dropping: i32 = 1;
      while ((used > 0 and dropping > 0)) {
        const ahead: i32 = station_stack[@intCast((used - 1))];
        if (price[@intCast(ahead)] >= price[@intCast(i)]) {
          used = used - 1;
        } else {
          dropping = 0;
        }
      }
      cheaper[@intCast(i)] = station_stack[@intCast((used - 1))];
      station_stack[@intCast(used)] = i;
      used = used + 1;
    }
    var stored: i32 = 0;
    var expense: i32 = 0;
    i = 0;
    while (i < 192) {
      var desired: i32 = 0;
      var j: i32 = i;
      while ((j < cheaper[@intCast(i)] and desired < capacity)) {
        desired = desired + energy[@intCast(j)];
        j = j + 1;
      }
      if (desired > capacity) {
        desired = capacity;
      }
      if (desired > stored) {
        expense = expense + ((desired - stored) * price[@intCast(i)]);
        stored = desired;
      }
      stored = stored - energy[@intCast(i)];
      i = i + 1;
    }
    digest = mix(digest, expense);
    route = route + 1;
  }
  return digest;
}
