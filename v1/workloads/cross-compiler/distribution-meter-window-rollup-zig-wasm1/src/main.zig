var district_energy: [72]i32 = @splat(0);
var district_revenue: [72]i32 = @splat(0);
var service_class: [72]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Reduces metered charging sessions into district tariff ledgers and reports interval deltas.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var billing_day: i32 = 0;
  while (billing_day < 24) {
    var district: i32 = 0;
    while (district < 72) {
      district_energy[@intCast(district)] = 0;
      district_revenue[@intCast(district)] = 0;
      service_class[@intCast(district)] = 0;
      district = district + 1;
    }
    var session: i32 = 0;
    while (session < 4096) {
      district = @rem((((session * 97) + (@divTrunc(session, 19) * 43)) + (billing_day * 31)), 72);
      const delivered: i32 = 40 + @rem((((session * 97) + (@divTrunc(session, 7) * 137)) + (billing_day * 41)), 931);
      const hour: i32 = @rem(((session * 19) + (billing_day * 17)), 24);
      var tariff: i32 = 17 + @rem(district, 9);
      if ((hour >= 16 and hour < 21)) {
        tariff = tariff + 11;
      }
      if (@rem((session + (billing_day * 7)), 37) == 0) {
        district_revenue[@intCast(district)] = district_revenue[@intCast(district)] - (delivered * tariff);
        district_energy[@intCast(district)] = district_energy[@intCast(district)] - delivered;
      } else {
        district_revenue[@intCast(district)] = district_revenue[@intCast(district)] + (delivered * tariff);
        district_energy[@intCast(district)] = district_energy[@intCast(district)] + delivered;
        service_class[@intCast(district)] = service_class[@intCast(district)] + 1;
      }
      session = session + 1;
    }
    district = 0;
    while (district < 72) {
      digest = mix(digest, (district_energy[@intCast(district)] + 1000000));
      digest = mix(digest, (district_revenue[@intCast(district)] + 3000000));
      digest = mix(digest, service_class[@intCast(district)]);
      district = district + 1;
    }
    billing_day = billing_day + 1;
  }
  return digest;
}
