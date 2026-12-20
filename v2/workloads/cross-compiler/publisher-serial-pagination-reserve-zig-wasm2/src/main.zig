var occupancy: [64]i32 = @splat(0);
var base_section: [64]i32 = @splat(0);
var revenue: [8]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&base_section, 0);
    @memset(&occupancy, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Allocates recurring journal advertisements to fixed page sections while balancing late editorial reservations.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var issue: i32 = 0;
  while (issue < 71) {
    resetWorkingSet();
    var page: i32 = 0;
    var service: i32 = 0;
    while (service < 8) {
      revenue[@intCast(service)] = 0;
      service = service + 1;
    }
    page = 0;
    while (page < 64) {
      base_section[@intCast(page)] = @rem(((3 * page) + (11 * issue)), 8);
      occupancy[@intCast(page)] = @rem(((17 * page) + (13 * issue)), 40);
      page = page + 1;
    }
    var job: i32 = 0;
    while (job < 243) {
      const section: i32 = @rem(((job * 67) + (19 * issue)), 8);
      const needed: i32 = 7 + @rem(((job * 29) + (issue * 7)), 37);
      const bid: i32 = 47 + @rem(((job * 31) + (issue * 13)), 204);
      var best: i32 = 64;
      var peak: i32 = 0;
      page = 0;
      while (page < 64) {
        if ((base_section[@intCast(page)] == section and (occupancy[@intCast(page)] + needed) <= 100 and occupancy[@intCast(page)] >= peak)) {
          peak = occupancy[@intCast(page)];
          best = page;
        }
        page = page + 1;
      }
      if (best < 64) {
        occupancy[@intCast(best)] = occupancy[@intCast(best)] + needed;
        revenue[@intCast(section)] = revenue[@intCast(section)] + (needed * bid);
      } else {
        revenue[@intCast(section)] = revenue[@intCast(section)] + @divTrunc(bid, 3);
      }
      job = job + 1;
    }
    service = 0;
    while (service < 8) {
      digest = mix(digest, revenue[@intCast(service)]);
      service = service + 1;
    }
    issue = issue + 1;
  }
  return digest;
}
