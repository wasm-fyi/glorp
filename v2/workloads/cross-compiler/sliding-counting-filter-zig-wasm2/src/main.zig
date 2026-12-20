var recent: [384]i32 = @splat(0);
var exact: [4096]i32 = @splat(0);
var hashed: [1024]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&hashed, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Tracks duplicate sensor sessions with three counting-filter projections and an exact active-window audit.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var site: i32 = 0;
  while (site < 30) {
    resetWorkingSet();
    var pos: i32 = 1024;
    pos = 0;
    while (pos < 4096) {
      exact[@intCast(pos)] = 0;
      pos = pos + 1;
    }
    var packet: i32 = 0;
    var predicted: i32 = 0;
    var duplicate: i32 = 0;
    var false_positive: i32 = 0;
    while (packet < 8192) {
      const slot: i32 = @rem(packet, 384);
      if (packet >= 384) {
        const previous_id: i32 = recent[@intCast(slot)];
        const a: i32 = @rem((((previous_id * 73) + (@divTrunc(previous_id, 13) * 31)) + (site * 29)), 1024);
        const b: i32 = @rem((((previous_id * 19) + (@divTrunc(previous_id, 31) * 47)) + (site * 17)), 1024);
        const c: i32 = @rem((((previous_id * 47) + (@divTrunc(previous_id, 11) * 73)) + (site * 13)), 1024);
        hashed[@intCast(a)] = hashed[@intCast(a)] - 1;
        hashed[@intCast(b)] = hashed[@intCast(b)] - 1;
        hashed[@intCast(c)] = hashed[@intCast(c)] - 1;
        exact[@intCast(previous_id)] = exact[@intCast(previous_id)] - 1;
      }
      var device_id: i32 = @rem((((packet * 193) + (@divTrunc(packet, 17) * 71)) + (site * 83)), 4096);
      if (@rem(((packet * 71) + (site * 29)), 83) < 34) {
        device_id = @rem((((packet * 53) + (@divTrunc(packet, 23) * 71)) + (site * 17)), 384);
      }
      const a: i32 = @rem((((device_id * 73) + (@divTrunc(device_id, 13) * 31)) + (site * 29)), 1024);
      const b: i32 = @rem((((device_id * 19) + (@divTrunc(device_id, 31) * 47)) + (site * 17)), 1024);
      const c: i32 = @rem((((device_id * 47) + (@divTrunc(device_id, 11) * 73)) + (site * 13)), 1024);
      if ((hashed[@intCast(a)] > 0 and hashed[@intCast(b)] > 0 and hashed[@intCast(c)] > 0)) {
        predicted = predicted + 1;
        if (exact[@intCast(device_id)] == 0) {
          false_positive = false_positive + 1;
        }
      }
      if (exact[@intCast(device_id)] > 0) {
        duplicate = duplicate + 1;
      }
      hashed[@intCast(a)] = hashed[@intCast(a)] + 1;
      hashed[@intCast(b)] = hashed[@intCast(b)] + 1;
      hashed[@intCast(c)] = hashed[@intCast(c)] + 1;
      exact[@intCast(device_id)] = exact[@intCast(device_id)] + 1;
      recent[@intCast(slot)] = device_id;
      if (@rem(packet, 67) == 0) {
        digest = mix(digest, predicted);
        digest = mix(digest, duplicate);
        digest = mix(digest, false_positive);
      }
      packet = packet + 1;
    }
    digest = mix(digest, predicted);
    digest = mix(digest, duplicate);
    digest = mix(digest, false_positive);
    site = site + 1;
  }
  return digest;
}
