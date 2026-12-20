var moisture: [128]i32 = @splat(0);
var duty: [128]i32 = @splat(0);
var flow: [128]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&duty, 0);
    @memset(&flow, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Integrates water usage and threshold driven valve duty in a multi-zone orchard across varying soil retention.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var weather: i32 = 0;
  while (weather < 36) {
    resetWorkingSet();
    var sector: i32 = 0;
    sector = 0;
    while (sector < 128) {
      moisture[@intCast(sector)] = @rem(((19 * sector) + (23 * weather)), 213) + 310;
      sector = sector + 1;
    }
    var tick: i32 = 0;
    while (tick < 218) {
      sector = 0;
      while (sector < 128) {
        var dry: i32 = @rem((((17 * sector) + (11 * tick)) + (weather * 5)), 14) + 2;
        const rain_amount: i32 = @rem(((7 * tick) + (weather * 19)), 89);
        if (rain_amount < 9) {
          dry = dry - 17;
        }
        if ((moisture[@intCast(sector)] < 290 and duty[@intCast(sector)] < 5)) {
          duty[@intCast(sector)] = duty[@intCast(sector)] + 1;
        } else if ((moisture[@intCast(sector)] > 431 and duty[@intCast(sector)] > 0)) {
          duty[@intCast(sector)] = duty[@intCast(sector)] - 1;
        }
        const delivered: i32 = duty[@intCast(sector)] * (3 + @rem(sector, 4));
        flow[@intCast(sector)] = flow[@intCast(sector)] + delivered;
        moisture[@intCast(sector)] = (moisture[@intCast(sector)] - dry) + delivered;
        sector = sector + 1;
      }
      tick = tick + 1;
    }
    sector = 0;
    while (sector < 128) {
      digest = mix(digest, ((moisture[@intCast(sector)] + (flow[@intCast(sector)] * 3)) + duty[@intCast(sector)]));
      sector = sector + 1;
    }
    weather = weather + 1;
  }
  return digest;
}
