var bags: [85]i32 = @splat(0);
var exchanges: [85]i32 = @splat(0);
var failures: [85]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&bags, 0);
    @memset(&exchanges, 0);
    @memset(&failures, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Assigns transit baggage to neighboring carousels using bounded lot capacity and inter-terminal exchange.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var schedule: i32 = 0;
  while (schedule < 31) {
    resetWorkingSet();
    var line_id: i32 = 0;
    var flight: i32 = 0;
    while (flight < 1910) {
      line_id = @rem((((17 * flight) + (5 * @divTrunc(flight, 13))) + (schedule * 11)), 85);
      const candidate: i32 = @rem((line_id + 23), 85);
      const load_size: i32 = 7 + @rem(((flight * 31) + (schedule * 13)), 147);
      if (((bags[@intCast(line_id)] + load_size) > 161 and (bags[@intCast(candidate)] + load_size) <= 161)) {
        exchanges[@intCast(line_id)] = exchanges[@intCast(line_id)] + load_size;
        line_id = candidate;
      }
      if ((bags[@intCast(line_id)] + load_size) > 161) {
        failures[@intCast(line_id)] = failures[@intCast(line_id)] + load_size;
      } else {
        bags[@intCast(line_id)] = bags[@intCast(line_id)] + load_size;
      }
      if (@rem(flight, 3) == 2) {
        const exit_line: i32 = @rem(((31 * flight) + schedule), 85);
        bags[@intCast(exit_line)] = @divTrunc(bags[@intCast(exit_line)], 3);
      }
      flight = flight + 1;
    }
    line_id = 0;
    while (line_id < 85) {
      digest = mix(digest, ((bags[@intCast(line_id)] + (3 * exchanges[@intCast(line_id)])) + (11 * failures[@intCast(line_id)])));
      line_id = line_id + 1;
    }
    schedule = schedule + 1;
  }
  return digest;
}
