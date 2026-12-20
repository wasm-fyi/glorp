var dependency_left: [1360]i32 = @splat(0);
var dependency_right: [1360]i32 = @splat(0);
var invalidation: [1360]i32 = @splat(0);
var visited_pass: [1360]i32 = @splat(0);
var job_duration: [1360]i32 = @splat(0);
var schedule: [1360]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&invalidation, 0);
    @memset(&visited_pass, 0);
    @memset(&schedule, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Expands overlapping build-cache invalidations through layered package dependencies, then schedules dirty outputs.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var checkout_id: i32 = 0;
  while (checkout_id < 24) {
    resetWorkingSet();
    var node_id: i32 = 0;
    while (node_id < 1360) {
      const stage: i32 = @divTrunc(node_id, 16);
      if (stage == 0) {
        dependency_left[@intCast(node_id)] = node_id;
        dependency_right[@intCast(node_id)] = node_id;
      } else {
        const parent_base: i32 = (stage - 1) * 16;
        const stripe: i32 = @rem(((node_id * 31) + (checkout_id * 17)), 16);
        dependency_left[@intCast(node_id)] = parent_base + stripe;
        dependency_right[@intCast(node_id)] = parent_base + @rem(((stripe + 1) + @rem(stage, 11)), 16);
      }
      job_duration[@intCast(node_id)] = 1 + @rem((((node_id * 47) + (checkout_id * 31)) + (stage * 17)), 59);
      node_id = node_id + 1;
    }
    var update: i32 = 0;
    while (update < 4) {
      const leaf: i32 = @rem((((checkout_id * 31) + (update * 47)) + @divTrunc(update, 7)), 16);
      invalidation[@intCast(leaf)] = update + 1;
      const lower: i32 = 16 + @rem(((checkout_id * 71) + (update * 13)), 640);
      invalidation[@intCast(lower)] = update + 1;
      var wave: i32 = 0;
      var changed: i32 = 1;
      while (changed > 0) {
        changed = 0;
        node_id = 1360;
        while (node_id > 16) {
          node_id = node_id - 1;
          if (invalidation[@intCast(node_id)] < (update + 1)) {
            const left: i32 = dependency_left[@intCast(node_id)];
            const right: i32 = dependency_right[@intCast(node_id)];
            if ((invalidation[@intCast(left)] == (update + 1) or invalidation[@intCast(right)] == (update + 1))) {
              invalidation[@intCast(node_id)] = update + 1;
              visited_pass[@intCast(node_id)] = wave + 1;
              changed = changed + 1;
            }
          }
        }
        wave = wave + 1;
      }
      node_id = 0;
      var duration: i32 = 0;
      while (node_id < 1360) {
        if (invalidation[@intCast(node_id)] == (update + 1)) {
          var delay: i32 = 0;
          if (node_id >= 16) {
            const left: i32 = dependency_left[@intCast(node_id)];
            const right: i32 = dependency_right[@intCast(node_id)];
            if (invalidation[@intCast(left)] == (update + 1)) {
              delay = schedule[@intCast(left)];
            }
            if ((invalidation[@intCast(right)] == (update + 1) and schedule[@intCast(right)] > delay)) {
              delay = schedule[@intCast(right)];
            }
          }
          duration = delay + job_duration[@intCast(node_id)];
          schedule[@intCast(node_id)] = duration;
          digest = mix(digest, ((17 * duration) + visited_pass[@intCast(node_id)]));
          visited_pass[@intCast(node_id)] = 0;
        }
        node_id = node_id + 1;
      }
      digest = mix(digest, wave);
      update = update + 1;
    }
    checkout_id = checkout_id + 1;
  }
  return digest;
}
