var last_time: [1536]i32 = @splat(0);
var last_zone: [1536]i32 = @splat(0);
var paid_today: [1536]i32 = @splat(0);
var day_of_card: [1536]i32 = @splat(0);
var operator_money: [12]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&operator_money, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Clears dated transit fare events with transfer windows, zone upgrades, daily caps, and operator settlement.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var trace: i32 = 0;
  while (trace < 20) {
    var card: i32 = 0;
    while (card < 1536) {
      day_of_card[@intCast(card)] = (-1);
      last_time[@intCast(card)] = (-720);
      last_zone[@intCast(card)] = 0;
      paid_today[@intCast(card)] = 0;
      card = card + 1;
    }
    var day: i32 = 0;
    while (day < 21) {
      resetWorkingSet();
      var operator: i32 = 0;
      while (operator < 12) {
        operator = operator + 1;
      }
      var event: i32 = 0;
      var waived: i32 = 0;
      while (event < 6144) {
        const minute: i32 = @divTrunc((event * 15), 64);
        const timepoint: i32 = (day * 1440) + minute;
        const region: i32 = @rem((((trace * 29) + (day * 7)) + @divTrunc(event, 96)), 37);
        card = @rem((((event * 109) + (@divTrunc(event, 13) * 37)) + (region * 41)), 1536);
        operator = @rem((((card * 19) + @divTrunc(event, 7)) + trace), 12);
        const zone: i32 = @rem(((@divTrunc(event, 17) + (operator * 3)) + (day * 5)), 8);
        var baseline: i32 = (140 + (53 * zone)) + (7 * @rem(operator, 3));
        var cap: i32 = 850 + (45 * @rem(card, 5));
        if (@rem(card, 11) < 4) {
          baseline = @divTrunc((baseline * 2), 3);
          cap = @divTrunc((cap * 2), 3);
        }
        if (day_of_card[@intCast(card)] != day) {
          day_of_card[@intCast(card)] = day;
          paid_today[@intCast(card)] = 0;
        }
        var fare: i32 = baseline;
        if ((timepoint - last_time[@intCast(card)]) <= 87) {
          const upgrade: i32 = zone - last_zone[@intCast(card)];
          fare = 0;
          if (upgrade > 0) {
            fare = 53 * upgrade;
          }
          if (fare > baseline) {
            fare = baseline;
          }
        }
        if ((paid_today[@intCast(card)] + fare) > cap) {
          fare = cap - paid_today[@intCast(card)];
        }
        waived = (waived + baseline) - fare;
        operator_money[@intCast(operator)] = operator_money[@intCast(operator)] + fare;
        paid_today[@intCast(card)] = paid_today[@intCast(card)] + fare;
        last_time[@intCast(card)] = timepoint;
        last_zone[@intCast(card)] = zone;
        event = event + 1;
      }
      digest = mix(digest, waived);
      operator = 0;
      while (operator < 12) {
        digest = mix(digest, operator_money[@intCast(operator)]);
        operator = operator + 1;
      }
      day = day + 1;
    }
    trace = trace + 1;
  }
  return digest;
}
